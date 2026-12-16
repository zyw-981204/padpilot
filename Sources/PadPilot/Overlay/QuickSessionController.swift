import AppKit
import SwiftUI
import PadPilotCore

final class QuickSessionController: NSObject, NSWindowDelegate {
    let model = SessionBrowserModel()
    let switcher = QuickSwitcherModel()
    var onChoose: ((WindowTarget) -> Void)?
    var onRefresh: (() -> Void)?
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?
    private var keyboardMonitor: Any?
    private var input = QuickSwitcherInput()
    private(set) var isOpen = false
    var isCreating: Bool { switcher.creating }

    func show() {
        guard !isOpen else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        input = QuickSwitcherInput()
        switcher.message = nil
        if !switcher.creating { switcher.workspace = nil; switcher.creationError = nil }
        model.beginLoading()
        if window == nil {
            let view = QuickSwitcherView(model: switcher, sessions: model,
                onChooseSession: { [weak self] in self?.chooseSession($0) },
                onChooseApp: { [weak self] in self?.chooseApplication($0) },
                onCommand: { [weak self] in self?.handle($0) },
                onRefresh: { [weak self] in self?.refresh() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "PadPilot · 快速切换"
            w.styleMask = [.titled, .closable, .resizable]
            w.setContentSize(NSSize(width: 850, height: 620))
            w.minSize = NSSize(width: 790, height: 570)
            w.center(); w.isReleasedWhenClosed = false; w.delegate = self
            w.level = .floating
            window = w
        }
        isOpen = true
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeMain()
        window?.makeFirstResponder(nil)
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, self.window?.isKeyWindow == true else { return event }
            let command: QuickSwitcherCommand
            let editing = self.window?.firstResponder is NSTextView
            switch event.keyCode {
            case 48 where !editing && self.switcher.workspace == nil:
                command = .page(event.modifierFlags.contains(.shift) ? -1 : 1)
            case 123, 124:
                if editing { return event }
                command = .group(event.keyCode == 123 ? -1 : 1)
            case 125: command = .row(1)
            case 126: command = .row(-1)
            case 36, 76: command = .confirm
            case 53: command = .cancel
            case 45 where event.modifierFlags.contains(.command): command = .create
            default: return event
            }
            self.handle(command)
            return nil
        }
        onRefresh?()
        Log.write("快速切换已打开：\(switcher.page.rawValue)")
    }

    func handle(_ event: PadEvent) {
        if let command = input.handle(event, at: ProcessInfo.processInfo.systemUptime) { handle(command) }
    }
    func focus() { guard isOpen else { return }; window?.makeKeyAndOrderFront(nil); window?.makeMain() }

    private func handle(_ command: QuickSwitcherCommand) {
        guard isOpen else { return }
        guard !switcher.creating else { return }
        switcher.message = nil
        if switcher.workspace != nil {
            switch command {
            case .cancel: switcher.workspace = nil; switcher.creationError = nil
            case .row(let offset): switcher.moveChoice(offset)
            case .confirm: create()
            default: break
            }
            return
        }
        if command == .cancel { close(restoreFocus: true, reason: "取消"); return }
        if case .page = command {
            switcher.page = switcher.page == .applications ? .sessions : .applications
            // Require a new stick excursion in the new page before repeating navigation.
            input = QuickSwitcherInput()
            window?.makeFirstResponder(nil)
            return
        }
        if switcher.page == .applications {
            switch command {
            case .row(let n): switcher.applications.moveRow(n)
            case .confirm: if let entry = switcher.applications.selected { chooseApplication(entry) }
            default: break
            }
            return
        }
        guard !model.loading, model.error == nil else {
            switcher.message = "正在读取 Orca 会话，或连接暂不可用。应用页仍可使用。"
            return
        }
        switch command {
        case .group(let n): model.selection.moveGroup(n)
        case .workspace(let n): model.selection.moveWorkspace(n)
        case .row(let n): model.selection.moveRow(n)
        case .confirm: if let entry = model.selection.selected { chooseSession(entry) }
        case .create: beginCreation()
        default: break
        }
    }

    private func chooseSession(_ entry: SessionEntry) {
        guard isOpen, !switcher.creating, !model.loading, model.error == nil else { return }
        guard entry.isAvailable else { switcher.message = "这个会话已关闭，请选择其他会话。"; return }
        close(restoreFocus: false, reason: "确认会话")
        onChoose?(entry.target)
    }

    private func chooseApplication(_ entry: QuickApplicationEntry) {
        guard isOpen, !switcher.creating else { return }
        // Recheck a running app immediately; a vanished row never launches an unrelated instance.
        guard entry.isAvailable,
              !NSRunningApplication.runningApplications(withBundleIdentifier: entry.target.app).isEmpty else {
            switcher.message = "这个应用或窗口已不可用，请刷新后重新选择。"; return
        }
        close(restoreFocus: false, reason: "确认应用")
        onChoose?(entry.target)
    }

    private func beginCreation() {
        guard let workspace = model.selection.creationWorkspace, workspace.canCreate else {
            switcher.message = "先选择本机的具体工作区或其中一个会话，再按 Y 新建。"; return
        }
        switcher.workspace = workspace
        switcher.choices = QuickLaunchChoice.choices(shortcuts: switcher.shortcuts ?? [], workspace: workspace)
        switcher.choiceID = switcher.choices.first?.id
        switcher.creationError = nil
        window?.makeFirstResponder(nil)
    }

    private func create() {
        guard !switcher.creating, switcher.creationError == nil,
              let workspace = switcher.workspace, let choice = switcher.choice else { return }
        switcher.creating = true
        Log.write("Orca 新建开始：\(choice.shortcut == nil ? "标准启动项" : "已选快捷方式")")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> OrcaTerminal in
                if let shortcut = choice.shortcut {
                    // A changed/deleted shortcut cannot run a stale saved command.
                    guard OrcaDesktopMetadata.readQuickCommands()?.contains(shortcut) == true else {
                        throw OrcaCreationError.unconfirmed
                    }
                    return try OrcaCLI.create(in: workspace, shortcut: shortcut)
                }
                guard let kind = choice.kind else { throw OrcaCreationError.unconfirmed }
                return try OrcaCLI.create(in: workspace, kind: kind)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.switcher.creating = false
                self.onRefresh?()
                switch result {
                case .success(let terminal):
                    Log.write("Orca 新建回执及目标校验通过")
                    self.switcher.workspace = nil
                    if self.isOpen, let target = terminal.target {
                        self.close(restoreFocus: false, reason: "新建完成")
                        self.onChoose?(WindowTarget(label: choice.label, app: OrcaSessionTarget.bundleId, titlePattern: nil, orca: target))
                    } else { self.switcher.message = "新会话已创建，可在 Orca 列表中选择。" }
                case .failure(let error):
                    self.switcher.creationError = error.localizedDescription
                    Log.write("Orca 新建结果待确认；未自动重试")
                }
            }
        }
    }

    private func refresh() { model.beginLoading(); onRefresh?() }

    func close(restoreFocus: Bool = false, reason: String = "失去焦点") {
        guard isOpen else { return }
        let ownedFocus = window?.isKeyWindow == true
        isOpen = false
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        keyboardMonitor = nil
        window?.orderOut(nil)
        if restoreFocus && ownedFocus { _ = previousApp?.activate(options: []) }
        Log.write("快速切换已关闭：\(reason)")
    }
    func windowWillClose(_ notification: Notification) { close(restoreFocus: true) }
    func windowDidResignKey(_ notification: Notification) { close() }
}
