import AppKit
import ApplicationServices
import PadPilotCore

final class WindowResolver {
    enum Result {
        case exactWindow(String)
        case exactTab(String)
        case appOnly(String)
        case launching(String)
        case reopened(String)
        case staleTab(String)
        case failed(String)
    }

    enum Availability {
        case ready, appOnly, missing, uninstalled
        var isStale: Bool { self != .ready }
        var isPermanentlyGone: Bool { self == .uninstalled }
    }

    private struct LiveTarget {
        let pid: pid_t
        let window: AXUIElement
        let tab: AXUIElement?
    }

    private enum Resolution {
        case found(LiveTarget)
        case missing
        case ambiguous
    }

    private var cache: [WindowTargetIdentity: LiveTarget] = [:]

    func isRunning(_ target: WindowTarget) -> Bool {
        runningApp(bundleId: target.app) != nil
    }

    func availability(of target: WindowTarget) -> Availability {
        guard let app = runningApp(bundleId: target.app) else {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.app) == nil
                ? .uninstalled : .missing
        }
        guard isPrecise(target) else { return .ready }
        if case .found = resolve(target, in: app) { return .ready }
        return .appOnly
    }

    func activity(of target: WindowTarget) -> SessionActivity {
        guard let app = runningApp(bundleId: target.app) else { return .gone }
        guard isPrecise(target) else {
            return SessionStatus.activity(ofTitle: focusedWindow(of: app).flatMap(AX.title))
        }
        guard case .found(let live) = resolve(target, in: app) else { return .gone }
        return SessionStatus.activity(ofTitle: live.tab.flatMap(AX.label) ?? AX.title(of: live.window))
    }

    func isPatrolable(_ target: WindowTarget) -> Bool {
        availability(of: target) == .ready
    }

    func activate(_ target: WindowTarget, launchIfNeeded: Bool = true) -> Result {
        guard let app = runningApp(bundleId: target.app) else {
            guard launchIfNeeded, !isPrecise(target) else {
                return .failed("\(target.label)：应用未打开，请先打开后再切换")
            }
            return launch(target)
        }
        guard isPrecise(target) else {
            if AX.windows(of: app).isEmpty { return reopen(target) }
            return app.activate(options: []) || app.isActive
                ? .appOnly(target.label) : .failed("\(target.label)：应用未能切到前台")
        }

        let live: LiveTarget
        switch resolve(target, in: app) {
        case .found(let found): live = found
        case .missing: return .staleTab(target.label)
        case .ambiguous:
            return .failed("\(target.label)：找到多个同名目标，请在窗口列表中重新选择")
        }
        if let tab = live.tab {
            if !AX.isSelected(tab) {
                let pressed = AXUIElementPerformAction(tab, kAXPressAction as CFString)
                guard pressed == .success else {
                    Log.write("标签切换失败：AXPress=\(pressed.rawValue) target=\(target.label)")
                    return .failed("\(target.label)：应用没有接受标签切换，请重新选择")
                }
            }
            guard AX.isSelected(tab) else {
                return .failed("\(target.label)：尚未确认标签已选中，请重试")
            }
        }
        guard raise(live.window, app: app) else {
            return .failed("\(target.label)：没有切到指定窗口，请重试或重新选择")
        }
        return live.tab == nil ? .exactWindow(target.label) : .exactTab(target.label)
    }

    func remember(_ item: DiscoveredTarget) {
        guard !item.isWholeApp, let window = item.runtimeWindow,
              let app = runningApp(bundleId: item.bundleId) else { return }
        let live = LiveTarget(pid: app.processIdentifier, window: window, tab: item.runtimeTab)
        if isValid(live, in: app) { cache[WindowTargetIdentity(item.windowTarget)] = live }
    }

    func retainTargets(_ targets: [WindowTarget]) {
        let retained = Set(targets.map(WindowTargetIdentity.init))
        cache = cache.filter { retained.contains($0.key) }
        invalidateCache()
    }

    // 健康检查只清理失效身份，标题变化或调手感不会丢掉仍存活的窗口。
    func invalidateCache() {
        cache = cache.filter { key, live in
            guard let app = runningApp(bundleId: key.app) else { return false }
            return isValid(live, in: app)
        }
    }

    private func resolve(_ target: WindowTarget, in app: NSRunningApplication) -> Resolution {
        let identity = WindowTargetIdentity(target)
        if let cached = cache[identity], isValid(cached, in: app) { return .found(cached) }
        cache[identity] = nil
        let windows = AX.windows(of: app).filter(AX.isStandardWindow)
        let candidates: [LiveTarget]
        let titles: [String]
        let pattern: String
        if let tabPattern = target.tabPattern {
            let scoped = windows.filter { window in
                target.titlePattern.map { TitleNormalizer.matches(title: AX.title(of: window) ?? "", pattern: $0) } ?? true
            }
            candidates = scoped.flatMap { window in
                AX.tabs(in: window).map { LiveTarget(pid: app.processIdentifier, window: window, tab: $0) }
            }
            titles = candidates.map { $0.tab.flatMap(AX.label) ?? "" }
            pattern = tabPattern
        } else if let titlePattern = target.titlePattern {
            candidates = windows.map { LiveTarget(pid: app.processIdentifier, window: $0, tab: nil) }
            titles = candidates.map { AX.title(of: $0.window) ?? "" }
            pattern = titlePattern
        } else {
            return .missing
        }
        switch WindowTargetMatch.resolve(titles: titles, pattern: pattern) {
        case .missing: return .missing
        case .ambiguous: return .ambiguous
        case .unique(let index):
            cache[identity] = candidates[index]
            return .found(candidates[index])
        }
    }

    private func isValid(_ live: LiveTarget, in app: NSRunningApplication) -> Bool {
        guard live.pid == app.processIdentifier, AX.belongs(live.window, to: app),
              AX.isAlive(live.window), AX.windows(of: app).contains(where: { CFEqual($0, live.window) }) else { return false }
        guard let tab = live.tab else { return true }
        return AX.belongs(tab, to: app) && AX.isAlive(tab)
            && AX.tabs(in: live.window).contains(where: { CFEqual($0, tab) })
    }

    private func isPrecise(_ target: WindowTarget) -> Bool {
        target.titlePattern != nil || target.tabPattern != nil
    }

    private func runningApp(bundleId: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first
    }

    private func focusedWindow(of app: NSRunningApplication) -> AXUIElement? {
        AX.element(AX.attr(AX.appElement(app), kAXFocusedWindowAttribute))
            ?? AX.element(AX.attr(AX.appElement(app), kAXMainWindowAttribute))
    }

    private func reopen(_ target: WindowTarget) -> Result {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.app) else {
            return .failed("\(target.label)：找不到应用")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return .reopened(target.label)
    }

    private func launch(_ target: WindowTarget) -> Result {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.app) else {
            return .failed("\(target.label)：应用尚未安装")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return .launching(target.label)
    }

    private func raise(_ window: AXUIElement, app: NSRunningApplication) -> Bool {
        if (AX.attr(window, kAXMinimizedAttribute) as? Bool) == true {
            guard AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { return false }
        }
        let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        let focused = AXUIElementSetAttributeValue(AX.appElement(app), kAXFocusedWindowAttribute as CFString, window)
        guard let selected = focusedWindow(of: app), CFEqual(selected, window) else {
            Log.write("窗口未确认：AXRaise=\(raised.rawValue) AXFocus=\(focused.rawValue)")
            return false
        }
        let activated = app.activate(options: []) || app.isActive
        guard activated, let selectedAfterActivation = focusedWindow(of: app), CFEqual(selectedAfterActivation, window) else {
            Log.write("应用激活后未确认目标窗口")
            return false
        }
        return true
    }

    func frontmostWindowTarget(excluding ownBundleId: String) -> WindowTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleId = app.bundleIdentifier, bundleId != ownBundleId else { return nil }
        let name = app.localizedName ?? bundleId
        guard let window = focusedWindow(of: app) else {
            return WindowTarget(label: name, app: bundleId, titlePattern: nil)
        }
        let selectedTabs = AX.tabs(in: window).filter(AX.isSelected)
        let tab = selectedTabs.count == 1 ? selectedTabs.first : nil
        let title = TitleNormalizer.strip(tab.flatMap(AX.label) ?? AX.title(of: window) ?? "")
        let pattern = "^" + NSRegularExpression.escapedPattern(for: title) + "$"
        let label = "\(name) · \(title.isEmpty ? "未命名窗口" : String(title.prefix(40)))"
        let target = WindowTarget(label: label, app: bundleId,
            titlePattern: tab == nil ? pattern : nil, tabPattern: tab == nil ? nil : pattern)
        cache[WindowTargetIdentity(target)] = LiveTarget(pid: app.processIdentifier, window: window, tab: tab)
        return target
    }
}
