import Foundation

/// 把 `hud:` 段的开关写回配置。
/// 和其它写入器一样只做外科手术：`hud:` 段不存在就补一个，存在就只改那一行，
/// 用户写的注释一个字节都不动。
public enum HUDWriter {

    public static func setEnabled(in yaml: String, enabled: Bool) throws -> String {
        var lines = yaml.components(separatedBy: "\n")
        let value = enabled ? "true" : "false"

        guard let hudIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "hud:"
        }) else {
            // 段不存在就补在末尾，省得用户手动去建
            if lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == false { lines.append("") }
            lines.append("hud:")
            lines.append("  enabled: \(value)")
            return lines.joined(separator: "\n")
        }

        // 段范围：直到下一个顶格 key
        var blockEnd = lines.count
        for i in (hudIndex + 1)..<lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !line.hasPrefix(" ") { blockEnd = i; break }
        }

        for i in (hudIndex + 1)..<blockEnd where lines[i].hasPrefix("  ") {
            let name = lines[i].dropFirst(2).prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
            guard name == "enabled" else { continue }
            let comment = lines[i].firstIndex(of: "#").map { String(lines[i][$0...]) }
            let entry = "  enabled: \(value)"
            lines[i] = comment.map { "\(entry)   \($0)" } ?? entry
            return lines.joined(separator: "\n")
        }

        // 段在但没有 enabled 这一行，插到段末（跳过尾部空行）
        var insertAt = blockEnd
        while insertAt > hudIndex + 1,
              lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            insertAt -= 1
        }
        lines.insert("  enabled: \(value)", at: insertAt)
        return lines.joined(separator: "\n")
    }
}
