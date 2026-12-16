import Foundation

public struct OrcaSessionTarget: Hashable, Sendable, Codable {
    public static let bundleId = "com.stablyai.orca"
    public let worktreeId: String
    public let tabId: String
    public let leafId: String
    public let hostId: String

    public init(worktreeId: String, tabId: String, leafId: String, hostId: String) {
        self.worktreeId = worktreeId
        self.tabId = tabId
        self.leafId = leafId
        self.hostId = hostId
    }
}

public enum OrcaSessionError: Error, Equatable, LocalizedError {
    case unavailable, invalidResponse, missingSession, ambiguousSession, incompleteListing, unconfirmedSwitch, timedOut

    public var errorDescription: String? {
        switch self {
        case .unavailable: return "未能连接 Orca，请先打开 Orca 后刷新。"
        case .invalidResponse: return "Orca 返回了无法识别的数据，请更新 Orca 后重试。"
        case .missingSession: return "这个 Orca 会话已关闭或被重新创建，请重新选择。"
        case .ambiguousSession: return "Orca 返回了多个相同目标，请刷新后重新选择。"
        case .incompleteListing: return "Orca 尚未提供完整的目标列表，请检查主机连接后刷新。"
        case .unconfirmedSwitch: return "Orca 尚未确认切到指定会话，请重试。"
        case .timedOut: return "等待 Orca 超时，切换结果未确认，请检查 Orca 后重试。"
        }
    }
}

public struct OrcaTerminal: Decodable, Hashable, Sendable, Identifiable {
    public let handle: String
    public let worktreeId: String
    public let tabId: String
    public let leafId: String
    public let executionHostId: String?
    public let title: String?
    public let paneTitle: String?
    public let worktreePath: String?
    public let agentIdentity: String?
    public let connected: Bool?
    public let orphaned: Bool?
    public var id: String { handle }

    public var target: OrcaSessionTarget? {
        guard let host = executionHostId,
              [worktreeId, tabId, leafId, host, handle].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        return OrcaSessionTarget(worktreeId: worktreeId, tabId: tabId, leafId: leafId, hostId: host)
    }

    public var displayName: String {
        let customName = paneTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !customName.isEmpty { return customName }
        let name = TitleNormalizer.strip(title ?? "")
        return name.isEmpty ? "Orca 终端" : name
    }

    public var detail: String {
        let path = worktreePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let folder = path.isEmpty ? nil : URL(fileURLWithPath: path).lastPathComponent
        return [folder, agentIdentity ?? "终端"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct OrcaSessionInventory: Decodable, Sendable {
    private struct HostScope: Decodable, Sendable {
        let hostIds: [String]
    }
    public let terminals: [OrcaTerminal]
    private let hostScope: HostScope?
    public let truncated: Bool?

    public var selectable: [OrcaTerminal] {
        terminals.filter {
            guard let target = $0.target else { return false }
            return $0.connected == true && $0.orphaned != true
                && hostScope?.hostIds.contains(target.hostId) == true
        }
    }

    public static func decode(_ data: Data) throws -> Self {
        guard let response = try? JSONDecoder().decode(OrcaResponse<Self>.self, from: data),
              response.ok, let result = response.result else { throw OrcaSessionError.invalidResponse }
        return result
    }

    public func resolve(_ target: OrcaSessionTarget) throws -> OrcaTerminal {
        let matches = selectable.filter { $0.target == target }
        if matches.count > 1 { throw OrcaSessionError.ambiguousSession }
        if let match = matches.first { return match }
        if truncated == true || hostScope?.hostIds.contains(target.hostId) != true {
            throw OrcaSessionError.incompleteListing
        }
        throw OrcaSessionError.missingSession
    }
}

private struct OrcaResponse<T: Decodable>: Decodable {
    let ok: Bool
    let result: T?
}

public enum OrcaSwitchReceipt {
    private struct Payload: Decodable {
        struct Focus: Decodable {
            let handle: String
            let tabId: String
            let worktreeId: String
            let navigated: Bool?
        }
        let focus: Focus
    }

    public static func verify(_ data: Data, terminal: OrcaTerminal) throws {
        guard let response = try? JSONDecoder().decode(OrcaResponse<Payload>.self, from: data),
              response.ok, let focus = response.result?.focus,
              focus.navigated == true,
              focus.handle == terminal.handle, focus.tabId == terminal.tabId,
              focus.worktreeId == terminal.worktreeId else { throw OrcaSessionError.unconfirmedSwitch }
    }
}
