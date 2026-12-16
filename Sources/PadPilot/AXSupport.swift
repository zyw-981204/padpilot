import AppKit
import ApplicationServices
import PadPilotCore

enum AX {
    static func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success
            ? value : nil
    }

    static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func appElement(_ app: NSRunningApplication) -> AXUIElement {
        AXUIElementCreateApplication(app.processIdentifier)
    }

    static func belongs(_ element: AXUIElement, to app: NSRunningApplication) -> Bool {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && pid == app.processIdentifier
    }

    static func windows(of app: NSRunningApplication) -> [AXUIElement] {
        attr(appElement(app), kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    static func title(of element: AXUIElement) -> String? {
        attr(element, kAXTitleAttribute) as? String
    }

    static func label(of element: AXUIElement) -> String? {
        let values = [title(of: element), attr(element, kAXDescriptionAttribute) as? String]
        guard let label = values.compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success,
           let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
           ["com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium", "com.microsoft.edgemac"].contains(bundleId) {
            return TitleNormalizer.chromiumTabTitle(label)
        }
        return label
    }

    static func isStandardWindow(_ window: AXUIElement) -> Bool {
        (attr(window, kAXSubroleAttribute) as? String) == "AXStandardWindow"
    }

    static func isAlive(_ element: AXUIElement) -> Bool {
        attr(element, kAXRoleAttribute) != nil
    }

    // 有界遍历全部标签栏，不把首个栏当成唯一一个。
    static func tabGroups(in element: AXUIElement) -> [AXUIElement] {
        var pending: [(AXUIElement, Int)] = [(element, 0)]
        var groups: [AXUIElement] = []
        var cursor = 0
        while cursor < pending.count && cursor < 512 {
            let (current, depth) = pending[cursor]
            cursor += 1
            if (attr(current, kAXRoleAttribute) as? String) == "AXTabGroup" {
                if !groups.contains(where: { CFEqual($0, current) }) { groups.append(current) }
                continue
            }
            guard depth < 12 else { continue }
            let children = attr(current, kAXChildrenAttribute) as? [AXUIElement] ?? []
            pending.append(contentsOf: children.prefix(max(0, 512 - pending.count)).map { ($0, depth + 1) })
        }
        return groups
    }

    static func tabButtons(of group: AXUIElement) -> [AXUIElement] {
        let tabs = attr(group, "AXTabs") as? [AXUIElement]
            ?? attr(group, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return tabs.filter {
            let role = attr($0, kAXRoleAttribute) as? String
            return role == "AXRadioButton" || role == "AXTabButton"
        }
    }

    static func tabs(in window: AXUIElement) -> [AXUIElement] {
        var tabs: [AXUIElement] = []
        for tab in tabGroups(in: window).flatMap(tabButtons) {
            if !tabs.contains(where: { CFEqual($0, tab) }) { tabs.append(tab) }
        }
        return tabs
    }

    static func isSelected(_ tab: AXUIElement) -> Bool {
        guard let value = attr(tab, kAXValueAttribute) ?? attr(tab, "AXSelected") else { return false }
        return (value as? Bool) ?? ((value as? Int).map { $0 != 0 } ?? false)
    }

    static func selectedTabTitle(in window: AXUIElement) -> String? {
        tabs(in: window).first(where: isSelected).flatMap(label)
    }
}
