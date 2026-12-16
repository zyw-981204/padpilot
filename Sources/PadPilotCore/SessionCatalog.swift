import Foundation

/// Optional desktop metadata enriches names and ordering; live CLI identities remain authoritative.
public struct SessionMetadata: Decodable, Sendable {
    public let kind: String
    public let id: String?
    public let name: String?
    public let workspace: String?
    public let group: String?
    public let path: String?
    public let host: String?
    public let tab: String?
    public let usedAt: Double?

    public init(kind: String, id: String? = nil, name: String? = nil, workspace: String? = nil,
                group: String? = nil, path: String? = nil, host: String? = nil,
                tab: String? = nil, usedAt: Double? = nil) {
        self.kind = kind; self.id = id; self.name = name; self.workspace = workspace
        self.group = group; self.path = path; self.host = host; self.tab = tab; self.usedAt = usedAt
    }
}

public struct SessionHistory: Codable, Equatable, Sendable {
    public struct Visit: Codable, Equatable, Sendable {
        public let target: OrcaSessionTarget
        public let usedAt: Double
    }
    public private(set) var visits: [Visit] = []
    public init() {}

    public mutating func record(_ target: OrcaSessionTarget, at time: Double) {
        guard time.isFinite, time > 0 else { return }
        visits.removeAll { $0.target == target }
        visits.insert(Visit(target: target, usedAt: time), at: 0)
        visits = Array(visits.prefix(100))
    }
}

public struct SessionEntry: Identifiable, Equatable, Sendable {
    public let id: OrcaSessionTarget
    public let name: String
    public let favoriteName: String?
    public let workspaceName: String
    public let groupID: String
    public let groupName: String
    public let agent: String?
    public let lastUsed: Double?
    public let isCurrent: Bool
    public var isAvailable = true

    public var workspaceID: String { sessionScopeKey(id.hostId, id.worktreeId) }

    public var target: WindowTarget {
        WindowTarget(label: name, app: OrcaSessionTarget.bundleId, titlePattern: nil, orca: id)
    }
    public var detail: String {
        [workspaceName, agent ?? "终端"].joined(separator: " · ")
    }
}

public struct SessionGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let entries: [SessionEntry]
    public var workspaceNames: [String: String] = [:]
    public var workspaceTargets: [String: OrcaWorkspaceTarget] = [:]
    public static let recentID = "recent"

    public var workspaces: [SessionWorkspace] {
        var order: [String] = []
        var seen = Set<String>()
        for entry in entries where seen.insert(entry.workspaceID).inserted { order.append(entry.workspaceID) }
        order += workspaceNames.keys.filter { !seen.contains($0) }.sorted { workspaceNames[$0]! < workspaceNames[$1]! }
        return order.map { id in
            let items = entries.filter { $0.workspaceID == id }
            let target = workspaceTargets[id] ?? items.first.map { entry in
                OrcaWorkspaceTarget(hostId: entry.id.hostId, worktreeId: entry.id.worktreeId,
                                    name: entry.workspaceName, groupName: entry.groupName)
            }
            return SessionWorkspace(id: id, name: workspaceNames[id] ?? items.first?.workspaceName ?? "工作区", entries: items, target: target)
        }
    }
}

public struct SessionWorkspace: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let entries: [SessionEntry]
    public var target: OrcaWorkspaceTarget? = nil
}

private func sessionScopeKey(_ host: String, _ identity: String) -> String { "\(host.utf8.count):\(host)\(identity)" }

public enum SessionCatalog {
    public static func groups(in inventory: OrcaSessionInventory, metadata: [SessionMetadata] = [],
                              history: SessionHistory = .init(), favorites: [WindowTarget] = [],
                              now: Double = Date().timeIntervalSince1970) -> [SessionGroup] {
        var active = metadata.first { $0.kind == "active" }
        if let savedAt = active?.usedAt, let latest = history.visits.first, latest.usedAt > savedAt {
            active = SessionMetadata(kind: "active", workspace: latest.target.worktreeId,
                                     host: latest.target.hostId, tab: latest.target.tabId, usedAt: latest.usedAt)
        }
        var seen = Set<OrcaSessionTarget>()
        let entries = inventory.selectable.compactMap { terminal -> SessionEntry? in
            guard let identity = terminal.target, seen.insert(identity).inserted else { return nil }
            let host = identity.hostId
            let workspace = identity.worktreeId
            let workspaceKey = "\(host)|\(workspace)"
            let matchKey: (SessionMetadata) -> Bool = {
                $0.workspace == workspaceKey || (host == "local" && $0.workspace == workspace)
            }
            let folder = metadata.first {
                $0.kind == "folder" && "folder:\($0.id ?? "")" == workspace && $0.host == host
            }
            let repo = metadata.first {
                $0.kind == "repo" && host == "local" && workspace.hasPrefix(($0.id ?? "") + "::")
            }
            let owner = folder ?? repo
            let project = metadata.first { $0.kind == "group" && $0.id == owner?.group && $0.id != nil }
            let path = nonempty(owner?.path) ?? nonempty(terminal.worktreePath)
            let fallback = workspace == "global-floating-terminal" ? "独立终端"
                : path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "工作区 \(workspace.suffix(6))"
            let workspaceName = nonempty(owner?.name) ?? fallback
            let groupName = nonempty(project?.name) ?? workspaceName
            let groupKey = project?.id.map { "project:\($0)" } ?? "workspace:\(workspace)"
            let tab = metadata.first { $0.kind == "tab" && $0.tab == identity.tabId && matchKey($0) }
            let visited = [tab?.usedAt, history.visits.first { $0.target == identity }?.usedAt]
                .compactMap { validTime($0, now: now) }.max()
            let favorite = favorites.first { $0.orca == identity }
            let name = nonempty(terminal.paneTitle) ?? nonempty(tab?.name) ?? terminal.displayName
            let isCurrent = active?.workspace == workspace && (active?.host ?? "local") == host
                && active?.tab == identity.tabId
            return SessionEntry(id: identity, name: name, favoriteName: nonempty(favorite?.label), workspaceName: workspaceName,
                                groupID: "\(host.utf8.count):\(host)\(groupKey)", groupName: groupName,
                                agent: terminal.agentIdentity, lastUsed: visited, isCurrent: isCurrent)
        }
        let current = entries.filter(\.isCurrent).sorted(by: precedes)
        let recent = current + entries.filter { !$0.isCurrent && $0.lastUsed != nil }.sorted(by: precedes)
        var grouped = Dictionary(grouping: entries, by: \.groupID).map { id, items in
            SessionGroup(id: id, name: items[0].groupName, entries: items.sorted(by: precedes))
        }
        for project in metadata where project.kind == "group" {
            guard let id = project.id, let name = nonempty(project.name) else { continue }
            let host = project.host ?? "local"
            guard !host.isEmpty else { continue }
            let groupID = sessionScopeKey(host, "project:\(id)")
            var names: [String: String] = [:]
            var targets: [String: OrcaWorkspaceTarget] = [:]
            for folder in metadata where folder.kind == "folder" && folder.group == id && folder.host == host {
                if let id = folder.id, let folderName = nonempty(folder.name) {
                    let key = sessionScopeKey(host, "folder:\(id)")
                    names[key] = folderName
                    targets[key] = OrcaWorkspaceTarget(hostId: host, worktreeId: "folder:\(id)", name: folderName, groupName: name)
                }
            }
            if let index = grouped.firstIndex(where: { $0.id == groupID }) {
                grouped[index].workspaceNames = names; grouped[index].workspaceTargets = targets
            } else { grouped.append(SessionGroup(id: groupID, name: name, entries: [], workspaceNames: names, workspaceTargets: targets)) }
        }
        grouped.sort { left, right in
            let l = left.entries.compactMap(\.lastUsed).max() ?? 0
            let r = right.entries.compactMap(\.lastUsed).max() ?? 0
            if l != r { return l > r }
            if left.name != right.name { return left.name.localizedStandardCompare(right.name) == .orderedAscending }
            return left.id < right.id
        }
        return [SessionGroup(id: SessionGroup.recentID, name: "最近使用", entries: Array(recent.prefix(10)))] + grouped
    }

    private static func nonempty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func validTime(_ value: Double?, now: Double) -> Double? {
        guard let value, value.isFinite, value > 0, value <= now + 300 else { return nil }
        return value
    }

    private static func precedes(_ a: SessionEntry, _ b: SessionEntry) -> Bool {
        if a.lastUsed != b.lastUsed { return (a.lastUsed ?? 0) > (b.lastUsed ?? 0) }
        if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
        if a.id.hostId != b.id.hostId { return a.id.hostId < b.id.hostId }
        if a.id.worktreeId != b.id.worktreeId { return a.id.worktreeId < b.id.worktreeId }
        if a.id.tabId != b.id.tabId { return a.id.tabId < b.id.tabId }
        return a.id.leafId < b.id.leafId
    }
}
