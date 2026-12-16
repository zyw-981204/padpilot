import AppKit
import PadPilotCore

/// 菜单栏图标 + 菜单。
final class MenuBarController: NSObject, NSMenuDelegate {

    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    var onReload: (() -> Void)?
    var onOpenConfig: (() -> Void)?
    var onBindSlot: ((Int) -> Void)?
    var onQuit: (() -> Void)?
    var onPreview: (() -> Void)?
    var onShowPanel: (() -> Void)?
    var onQuickSelect: (() -> Void)?
    var onToggleHUD: (() -> Void)?
    /// HUD 当前开着没有，用来给菜单项打勾
    var isHUDVisible: () -> Bool = { false }

    private var padConnected = false
    private var padName: String?
    private var hapticsAvailable = false

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        statusItem.button?.image = NSImage(
            systemSymbolName: "gamecontroller", accessibilityDescription: "PadPilot")
        statusItem.button?.image?.isTemplate = true
        menu.delegate = self
        statusItem.menu = menu
        rebuild()
    }

    func update(connected: Bool, name: String?, haptics: Bool) {
        padConnected = connected
        padName = name
        hapticsAvailable = haptics
        statusItem.button?.image = NSImage(
            systemSymbolName: connected ? "gamecontroller.fill" : "gamecontroller",
            accessibilityDescription: "PadPilot")
        statusItem.button?.image?.isTemplate = true
        rebuild()
    }

    func menuWillOpen(_ menu: NSMenu) { rebuild() }

    private func rebuild() {
        menu.removeAllItems()

        let status = padConnected ? "● 已连接\(padName.map { "：\($0)" } ?? "")" : "○ 手柄未连接"
        let statusItem = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        if !padConnected {
            let hint = NSMenuItem(title: "  拨到 X 档（蓝灯）后按主页键回连", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        if padConnected && !hapticsAvailable {
            let hint = NSMenuItem(title: "  （此手柄不支持震动反馈）", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }

        menu.addItem(.separator())

        let quick = NSMenuItem(title: "快速切换…", action: #selector(quickSelect), keyEquivalent: "")
        quick.target = self
        menu.addItem(quick)

        let panelItem = NSMenuItem(title: "打开控制面板…", action: #selector(showPanel), keyEquivalent: "")
        panelItem.target = self
        menu.addItem(panelItem)

        let hudItem = NSMenuItem(title: "会话状态 HUD", action: #selector(toggleHUD), keyEquivalent: "")
        hudItem.target = self
        hudItem.state = isHUDVisible() ? .on : .off
        menu.addItem(hudItem)

        menu.addItem(.separator())

        let bindMenu = NSMenu()
        for slot in 1...8 {
            let item = NSMenuItem(
                title: "槽位 \(slot)", action: #selector(bindSlot(_:)), keyEquivalent: "")
            item.target = self
            item.tag = slot
            bindMenu.addItem(item)
        }
        let bindRoot = NSMenuItem(title: "把当前最前窗口绑定到…", action: nil, keyEquivalent: "")
        menu.setSubmenu(bindMenu, for: bindRoot)
        menu.addItem(bindRoot)

        menu.addItem(.separator())

        let open = NSMenuItem(title: "打开配置文件", action: #selector(openConfig), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)

        let reload = NSMenuItem(title: "重新加载配置", action: #selector(reload), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)

        let preview = NSMenuItem(title: "预览雷达菜单", action: #selector(preview), keyEquivalent: "p")
        preview.target = self
        menu.addItem(preview)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 PadPilot", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func bindSlot(_ sender: NSMenuItem) { onBindSlot?(sender.tag) }
    @objc private func openConfig() { onOpenConfig?() }
    @objc private func reload() { onReload?() }
    @objc private func preview() { onPreview?() }
    @objc private func showPanel() { onShowPanel?() }
    @objc private func quickSelect() { onQuickSelect?() }
    @objc private func toggleHUD() { onToggleHUD?() }
    @objc private func quit() { onQuit?() }
}
