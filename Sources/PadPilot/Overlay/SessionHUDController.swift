import AppKit
import SwiftUI
import PadPilotCore

/// 会话状态 HUD 的窗口。
///
/// 【硬约束】必须是 `.nonactivatingPanel` 且 `ignoresMouseEvents = true`。
/// 它常驻在屏幕角上，一旦能抢焦点或者吃掉点击，就会在你正干活的时候碍事 ——
/// 这是整个项目里最不能破的一条：叠加层只许看，不许拦。
final class SessionHUDController {

    private var panel: NSPanel?
    private(set) var isVisible = false

    private var snapshots: [SessionSnapshot] = []
    private var current: String?
    private var corner: HUDCorner = .topRight

    func show(corner: HUDCorner) {
        self.corner = corner
        ensurePanel()
        isVisible = true
        render()
        panel?.orderFrontRegardless()
        Log.write("HUD 显示: frame=\(panel?.frame ?? .zero) visible=\(panel?.isVisible ?? false)")
    }

    func hide() {
        isVisible = false
        panel?.orderOut(nil)
    }

    @discardableResult
    func toggle(corner: HUDCorner) -> Bool {
        if isVisible { hide() } else { show(corner: corner) }
        return isVisible
    }

    func update(snapshots: [SessionSnapshot], current: String?, corner: HUDCorner) {
        self.snapshots = snapshots
        self.current = current
        self.corner = corner
        guard isVisible else { return }
        render()
    }

    /// 只推进时长文字，不重新查 AX
    func tick() {
        guard isVisible else { return }
        render()
    }

    // MARK: -

    private func ensurePanel() {
        guard panel == nil else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true          // 只许看，不许拦
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel = p
    }

    private func render() {
        guard let panel else { return }
        let view = SessionHUDView(snapshots: snapshots,
                                  current: current,
                                  now: ProcessInfo.processInfo.systemUptime)
        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        hosting.frame.size = hosting.fittingSize
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        reposition(size: hosting.fittingSize)
    }

    private func reposition(size: NSSize) {
        guard let panel, let screen = NSScreen.main else { return }
        // visibleFrame 已经避开菜单栏和 Dock，直接贴边即可
        let area = screen.visibleFrame
        let margin: CGFloat = 16
        let x: CGFloat
        let y: CGFloat
        switch corner {
        case .topLeft, .bottomLeft:   x = area.minX + margin
        case .topRight, .bottomRight: x = area.maxX - size.width - margin
        }
        switch corner {
        case .topLeft, .topRight:         y = area.maxY - size.height - margin
        case .bottomLeft, .bottomRight:   y = area.minY + margin
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
