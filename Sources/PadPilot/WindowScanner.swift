import AppKit
import ApplicationServices
import PadPilotCore

struct DiscoveredTarget: Identifiable, Equatable {
    let id: String
    let appName: String
    let bundleId: String
    let title: String
    let isTab: Bool
    let isWholeApp: Bool
    let detail: String
    let runtimeWindow: AXUIElement?
    let runtimeTab: AXUIElement?
    let orcaSession: OrcaSessionTarget?

    init(id: String, appName: String, bundleId: String, title: String,
         isTab: Bool, isWholeApp: Bool, detail: String? = nil,
         runtimeWindow: AXUIElement? = nil, runtimeTab: AXUIElement? = nil,
         orcaSession: OrcaSessionTarget? = nil) {
        self.id = id
        self.appName = appName
        self.bundleId = bundleId
        self.title = title
        self.isTab = isTab
        self.isWholeApp = isWholeApp
        self.detail = detail ?? (isWholeApp ? "切换到这个应用，标题变化也不受影响" : isTab ? "标签页" : "窗口")
        self.runtimeWindow = runtimeWindow
        self.runtimeTab = runtimeTab
        self.orcaSession = orcaSession
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.windowTarget == rhs.windowTarget && lhs.detail == rhs.detail
    }

    var windowTarget: WindowTarget {
        if let orcaSession {
            return WindowTarget(label: title, app: OrcaSessionTarget.bundleId, titlePattern: nil, orca: orcaSession)
        }
        if isWholeApp {
            return WindowTarget(label: appName, app: bundleId, titlePattern: nil)
        }
        let pattern = "^" + NSRegularExpression.escapedPattern(for: title) + "$"
        let name = title.isEmpty ? "未命名窗口" : title
        return WindowTarget(label: "\(appName) · \(name.prefix(40))", app: bundleId,
                            titlePattern: isTab ? nil : pattern,
                            tabPattern: isTab ? pattern : nil)
    }

    static func orca(_ terminal: OrcaTerminal) -> DiscoveredTarget? {
        guard let target = terminal.target else { return nil }
        return DiscoveredTarget(id: "orca|\(terminal.handle)", appName: "Orca", bundleId: OrcaSessionTarget.bundleId,
                                title: terminal.displayName, isTab: false, isWholeApp: false,
                                detail: terminal.detail, orcaSession: target)
    }

    static func session(_ entry: SessionEntry) -> DiscoveredTarget {
        DiscoveredTarget(id: "orca|\(entry.id.hostId)|\(entry.id.worktreeId)|\(entry.id.tabId)|\(entry.id.leafId)",
                         appName: "Orca", bundleId: OrcaSessionTarget.bundleId, title: entry.name,
                         isTab: false, isWholeApp: false, detail: entry.detail, orcaSession: entry.id)
    }
}

enum WindowScanner {
    static func scan(excluding ownBundleId: String) -> [DiscoveredTarget] {
        var results: [DiscoveredTarget] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bundleId = app.bundleIdentifier,
                  bundleId != ownBundleId else { continue }
            let appName = app.localizedName ?? bundleId
            let prefix = "\(bundleId)|\(app.processIdentifier)"
            results.append(DiscoveredTarget(id: "\(prefix)|app", appName: appName,
                bundleId: bundleId, title: appName, isTab: false, isWholeApp: true))

            for (windowIndex, window) in AX.windows(of: app).filter(AX.isStandardWindow).enumerated() {
                let windowTitle = TitleNormalizer.strip(AX.title(of: window) ?? "")
                let windowId = "\(prefix)|window|\(CFHash(window))|\(windowIndex)"
                let windowDetail = "窗口 \(windowIndex + 1)" + (windowTitle.isEmpty ? "" : " · \(windowTitle)")
                results.append(DiscoveredTarget(id: windowId, appName: appName,
                    bundleId: bundleId, title: windowTitle, isTab: false, isWholeApp: false,
                    detail: windowDetail, runtimeWindow: window))
                for (tabIndex, tab) in AX.tabs(in: window).enumerated() {
                    guard let raw = AX.label(of: tab) else { continue }
                    let title = TitleNormalizer.strip(raw)
                    guard !title.isEmpty else { continue }
                    results.append(DiscoveredTarget(id: "\(windowId)|tab|\(CFHash(tab))|\(tabIndex)",
                        appName: appName, bundleId: bundleId, title: title, isTab: true,
                        isWholeApp: false, detail: "\(windowDetail) · 标签 \(tabIndex + 1)",
                        runtimeWindow: window, runtimeTab: tab))
                }
            }
        }
        return results
    }
}
