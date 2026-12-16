import Foundation

/// 把 `input:` 段里的单个标量写回配置。
/// 手感参数（鼠标灵敏度这类）要一边试一边调，滑块拖完就得存下来，
/// 所以需要一个能原地改单个值、不动其它内容的写入器。
public enum InputWriter {

    /// 写字符串标量（mouseStick 这类枚举值）。复用同一套定位逻辑。
    public static func setString(in yaml: String, section: String = "input",
                                 key: String, value: String) throws -> String {
        try setRendered(in: yaml, section: section, key: key, rendered: value)
    }

    public static func setValue(in yaml: String, section: String = "input",
                               key: String, value: Double) throws -> String {
        try setRendered(in: yaml, section: section, key: key, rendered: format(value))
    }

    private static func setRendered(in yaml: String, section: String,
                                    key: String, rendered: String) throws -> String {
        var lines = yaml.components(separatedBy: "\n")
        guard let inputIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "\(section):"
        }) else {
            // 段不存在就补一个，省得用户手动去建
            lines.append("")
            lines.append("\(section):")
            lines.append("  \(key): \(rendered)")
            return lines.joined(separator: "\n")
        }

        // 段范围：直到下一个顶格 key
        var blockEnd = lines.count
        for i in (inputIndex + 1)..<lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !line.hasPrefix(" ") { blockEnd = i; break }
        }

        let entry = "  \(key): \(rendered)"

        // 已存在就原地替换，保留行尾注释
        for i in (inputIndex + 1)..<blockEnd {
            let line = lines[i]
            guard line.hasPrefix("  ") else { continue }
            let name = line.dropFirst(2).prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
            guard name == key else { continue }
            let comment = line.firstIndex(of: "#").map { String(line[$0...]) }
            lines[i] = comment.map { "\(entry)   \($0)" } ?? entry
            return lines.joined(separator: "\n")
        }

        // 不存在就插到段末（跳过尾部空行）
        var insertAt = blockEnd
        while insertAt > inputIndex + 1,
              lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            insertAt -= 1
        }
        lines.insert(entry, at: insertAt)
        return lines.joined(separator: "\n")
    }

    /// 整数值不写成 1500.0，配置文件更耐看
    private static func format(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9
            ? String(Int(value))
            : String(format: "%.2f", value)
    }
}
