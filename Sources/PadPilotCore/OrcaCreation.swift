import Foundation

public struct OrcaWorkspaceTarget: Equatable, Sendable {
    public let hostId: String
    public let worktreeId: String
    public let name: String
    public let groupName: String
    public init(hostId: String, worktreeId: String, name: String, groupName: String) {
        self.hostId = hostId; self.worktreeId = worktreeId; self.name = name; self.groupName = groupName
    }
    public var canCreate: Bool {
        hostId == "local" && !worktreeId.isEmpty && worktreeId != "global-floating-terminal"
    }
}

public enum OrcaCreationKind: String, CaseIterable, Sendable {
    case codex, claude, terminal
    public var displayName: String {
        switch self { case .codex: return "Codex"; case .claude: return "Claude"; case .terminal: return "空终端" }
    }
}

/// Read-only snapshot of Orca's saved launcher shortcuts. Bodies never appear in logs/UI.
public struct OrcaQuickCommand: Decodable, Equatable, Sendable, Identifiable {
    public struct Scope: Decodable, Equatable, Sendable {
        public let type: String
        public let repoId: String?
    }
    public let id: String
    public let label: String
    public let action: String?
    public let command: String?
    public let appendEnter: Bool?
    public let agent: String?
    public let prompt: String?
    public let scope: Scope?

    public func isApplicable(to workspace: OrcaWorkspaceTarget) -> Bool {
        guard !id.isEmpty, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let scope, scope.type != "global" {
            guard scope.type == "repo", let repo = scope.repoId, !repo.isEmpty,
                  workspace.worktreeId.hasPrefix(repo + "::") else { return false }
        }
        if action == "agent-prompt" {
            return agent?.isEmpty == false && prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        return (action == nil || action == "terminal-command")
            && command?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
    public func arguments(in workspace: OrcaWorkspaceTarget) -> [String] {
        let selector = "id:" + workspace.worktreeId
        if action == "agent-prompt" {
            return ["agent", "launch", "--agent", agent ?? "", "--prompt", prompt ?? "", "--surface", "terminal",
                    "--worktree", selector, "--json"]
        }
        // Orca's new-tab launcher runs saved commands even when insert-mode appendEnter is false.
        let flattened = (command ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "; ")
        return ["terminal", "create", "--worktree", selector, "--title", label, "--command", flattened, "--json"]
    }
}

public enum OrcaCreationError: Error, LocalizedError {
    case unsupportedWorkspace, unconfirmed
    public var errorDescription: String? {
        switch self {
        case .unsupportedWorkspace: return "请选择本机的具体工作区；远端和独立终端暂不支持新建。"
        case .unconfirmed: return "创建结果尚未确认。请返回列表刷新检查是否已创建，再决定是否新建，避免重复。"
        }
    }
}

/// A mutation reply supplies a handle; only a matching live inventory proves the new target.
public struct OrcaCreationReceipt: Equatable, Sendable {
    public let handle: String
    public let worktreeId: String
    public let hostId: String?
    public static func decode(_ data: Data, kind: OrcaCreationKind, workspace: OrcaWorkspaceTarget) throws -> Self {
        struct Response: Decodable {
            struct Result: Decodable {
                struct Terminal: Decodable { let handle: String; let worktreeId: String; let executionHostId: String? }
                struct Outcome: Decodable { let kind: String; let handle: String }
                let terminal: Terminal?
                let outcome: Outcome?
                let worktreeId: String?
            }
            let ok: Bool
            let result: Result?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data), response.ok,
              let result = response.result else { throw OrcaCreationError.unconfirmed }
        let receipt: Self
        if kind == .terminal, let terminal = result.terminal {
            receipt = Self(handle: terminal.handle, worktreeId: terminal.worktreeId, hostId: terminal.executionHostId)
        } else if kind != .terminal, let outcome = result.outcome, outcome.kind == "terminal", let worktree = result.worktreeId {
            receipt = Self(handle: outcome.handle, worktreeId: worktree, hostId: nil)
        } else { throw OrcaCreationError.unconfirmed }
        guard !receipt.handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              receipt.worktreeId == workspace.worktreeId,
              receipt.hostId == nil || receipt.hostId == workspace.hostId else { throw OrcaCreationError.unconfirmed }
        return receipt
    }
    public func resolve(in inventory: OrcaSessionInventory, workspace: OrcaWorkspaceTarget) throws -> OrcaTerminal {
        let matches = inventory.selectable.filter {
            $0.handle == handle && $0.worktreeId == workspace.worktreeId && $0.executionHostId == workspace.hostId
        }
        guard matches.count == 1, let terminal = matches.first else { throw OrcaCreationError.unconfirmed }
        return terminal
    }
}
