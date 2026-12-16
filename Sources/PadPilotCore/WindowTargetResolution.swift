import Foundation

/// 展示名称可以重复或修改，不能用来识别实际的窗口。
public struct WindowTargetIdentity: Hashable, Sendable {
    public let app: String
    public let titlePattern: String?
    public let tabPattern: String?
    public let orca: OrcaSessionTarget?

    public init(_ target: WindowTarget) {
        app = target.app
        titlePattern = target.titlePattern
        tabPattern = target.tabPattern
        orca = target.orca
    }
}

public enum WindowTargetMatch: Equatable, Sendable {
    case missing
    case unique(Int)
    case ambiguous

    public static func resolve(titles: [String], pattern: String) -> WindowTargetMatch {
        var match: Int?
        for (index, title) in titles.enumerated() where TitleNormalizer.matches(title: title, pattern: pattern) {
            guard match == nil else { return .ambiguous }
            match = index
        }
        return match.map(WindowTargetMatch.unique) ?? .missing
    }
}
