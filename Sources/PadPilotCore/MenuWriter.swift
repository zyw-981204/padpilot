import Foundation

/// 把目标条目写进菜单。和 BindingWriter 一样只做外科手术，不整体重新序列化，
/// 这样用户写的注释和其它段落一个字节都不会动。
public enum MenuWriter {

    public static func render(_ target: WindowTarget) -> String {
        var s = "    - { label: \"\(escape(target.label))\", app: \"\(target.app)\""
        if let t = target.titlePattern { s += ", title: \"\(escape(t))\"" }
        if let t = target.tabPattern { s += ", tab: \"\(escape(t))\"" }
        if let orca = target.orca {
            s += ", orca: { worktree: \"\(escape(orca.worktreeId))\", tab: \"\(escape(orca.tabId))\", pane: \"\(escape(orca.leafId))\", host: \"\(escape(orca.hostId))\" }"
        }
        return s + " }"
    }

    /// 把目标写进 `menus.<menu>` 的第 slot 项（1 起数）。
    /// slot 超出现有条目数就追加到末尾。
    public static func setItem(in yaml: String,
                               menu: String,
                               slot: Int,
                               target: WindowTarget) throws -> String {
        try edit(yaml: yaml, menu: menu) { items, menuIndex, lines in
            let entry = render(target)
            if slot >= 1, slot <= items.count {
                lines[items[slot - 1]] = entry
            } else if let last = items.last {
                lines.insert(entry, at: last + 1)
            } else {
                insertFirst(entry, at: menuIndex, lines: &lines)
            }
        }
    }

    public static func appendItem(in yaml: String,
                                  menu: String,
                                  target: WindowTarget) throws -> String {
        try edit(yaml: yaml, menu: menu) { items, menuIndex, lines in
            let entry = render(target)
            if let last = items.last {
                lines.insert(entry, at: last + 1)
            } else {
                insertFirst(entry, at: menuIndex, lines: &lines)
            }
        }
    }

    public static func removeItem(in yaml: String, menu: String, slot: Int) throws -> String {
        try edit(yaml: yaml, menu: menu) { items, menuIndex, lines in
            guard slot >= 1, slot <= items.count else {
                throw ConfigError("menus.\(menu) 没有第 \(slot) 项")
            }
            lines.remove(at: items[slot - 1])
            if items.count == 1, let colon = lines[menuIndex].firstIndex(of: ":") {
                lines[menuIndex].insert(contentsOf: " []", at: lines[menuIndex].index(after: colon))
            }
        }
    }

    // MARK: -

    /// 定位 `menus.<menu>` 段里所有条目行的下标，交给 body 改，再拼回去
    private static func edit(yaml: String,
                             menu: String,
                             _ body: ([Int], Int, inout [String]) throws -> Void) throws -> String {
        var lines = yaml.components(separatedBy: "\n")

        guard let menusIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "menus:"
        }) else {
            throw ConfigError("配置里找不到 menus: 段")
        }
        guard let menuIndex = lines[menusIndex...].firstIndex(where: {
            $0.hasPrefix("  \(menu):") || $0.hasPrefix("  \(menu) :")
        }) else {
            throw ConfigError("配置里找不到 menus.\(menu)")
        }

        // 该菜单的条目：紧随其后、以 "    - " 开头的行；
        // 遇到同级或更浅的 key 就结束
        var itemIndexes: [Int] = []
        var i = menuIndex + 1
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { i += 1; continue }
            if line.hasPrefix("    - ") { itemIndexes.append(i); i += 1; continue }
            if !line.hasPrefix("    ") { break }   // 下一个菜单或下一个顶层段
            i += 1
        }

        try body(itemIndexes, menuIndex, &lines)
        return lines.joined(separator: "\n")
    }

    private static func insertFirst(_ entry: String, at menuIndex: Int, lines: inout [String]) {
        lines[menuIndex] = lines[menuIndex].replacingOccurrences(
            of: #"(:\s*)\[\]"#, with: "$1", options: .regularExpression)
        lines.insert(entry, at: menuIndex + 1)
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
         .replacingOccurrences(of: "\n", with: "\\n")
         .replacingOccurrences(of: "\r", with: "\\r")
         .replacingOccurrences(of: "\t", with: "\\t")
    }
}
