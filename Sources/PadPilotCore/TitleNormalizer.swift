import Foundation

/// 窗口 / tab 标题的归一化。
///
/// 【为什么需要】终端里跑 agent 时，标题开头常有一个**会变的状态字符**：
/// 空闲是 `✳`，运行中是 `◐ ◓ ◑ ◒` 循环。
/// 拿原始标题做正则匹配，spinner 转一格就失配 —— 这是实测踩到的坑。
public enum TitleNormalizer {

    /// Chromium 的辅助功能描述会在标题后附加实时内存提示。
    public static func chromiumTabTitle(_ description: String) -> String {
        description.replacingOccurrences(
            of: #"\s+-\s+(?:内存用量高?|内存用量|Memory usage|High memory usage)\s*(?:-|:)\s*[0-9.,]+\s*[KMGT]?B$"#,
            with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// 剥掉开头的状态字符和空白，保留真正有信息量的部分。
    ///
    ///     "◐ ShanWan Q37Pro 使用指南" → "ShanWan Q37Pro 使用指南"
    ///     "✳ 个人记忆系统调研"        → "个人记忆系统调研"
    ///     "任务开发"                  → "任务开发"
    ///     "~/Projects/demo"           → "~/Projects/demo"    （~ 和 / 是有意义的，不剥）
    public static func strip(_ title: String) -> String {
        var rest = Substring(title)
        while let first = rest.first, first.isWhitespace || isStatusGlyph(first) {
            rest = rest.dropFirst()
        }
        return String(rest).trimmingCharacters(in: .whitespaces)
    }

    private static func isStatusGlyph(_ c: Character) -> Bool {
        SessionStatus.activity(ofTitle: String(c)) != .plain || ["✅", "❌", "⚠️"].contains(c)
    }

    /// 只剥掉已知状态符号，保留正则的锚点、转义及有意义的标题标点。
    public static func matches(title: String, pattern: String) -> Bool {
        let normalizedTitle = strip(title)
        let normalizedPattern = strip(pattern)
        guard !normalizedPattern.isEmpty else { return false }
        guard let regex = try? NSRegularExpression(
            pattern: normalizedPattern, options: [.caseInsensitive]) else {
            // 不是合法正则就退化成子串包含，别因为用户写了个 `(` 就整条失效
            return normalizedTitle.localizedCaseInsensitiveContains(normalizedPattern)
        }
        let range = NSRange(normalizedTitle.startIndex..., in: normalizedTitle)
        return regex.firstMatch(in: normalizedTitle, range: range) != nil
    }
}
