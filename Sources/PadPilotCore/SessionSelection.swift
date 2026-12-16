import Foundation

/// Refresh content while retaining row order and the selected identity.
public struct SessionSelection: Equatable, Sendable {
    public private(set) var groups: [SessionGroup]
    public var search = "" { didSet { row = 0 } }
    public private(set) var groupIndex = 0
    public private(set) var workspaceID: String?
    private var row = 0

    public init(groups: [SessionGroup] = []) {
        self.groups = groups
        row = groups.first?.entries.firstIndex(where: { !$0.isCurrent }) ?? 0
    }
    public var group: SessionGroup? { groups.indices.contains(groupIndex) ? groups[groupIndex] : nil }
    public var current: SessionEntry? { groups.dropFirst().flatMap(\.entries).first { $0.isCurrent && $0.isAvailable } }
    public var sections: [SessionWorkspace] {
        guard let group else { return [] }
        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [SessionWorkspace(id: "search", name: "搜索结果", entries: searchResults)]
        }
        if group.id == SessionGroup.recentID {
            return [SessionWorkspace(id: "recent", name: "最近使用", entries: group.entries)]
        }
        return group.workspaces.filter { workspaceID == nil || $0.id == workspaceID }
    }
    public var entries: [SessionEntry] {
        sections.flatMap(\.entries)
    }
    private var searchResults: [SessionEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.dropFirst().flatMap(\.entries).filter {
            "\($0.name) \($0.favoriteName ?? "") \($0.workspaceName) \($0.groupName) \($0.agent ?? "")".localizedCaseInsensitiveContains(query)
        }
    }
    public var creationWorkspace: OrcaWorkspaceTarget? {
        if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let workspaceID {
            return group?.workspaces.first { $0.id == workspaceID }?.target
        }
        guard let selected, selected.isAvailable else { return nil }
        let target = OrcaWorkspaceTarget(hostId: selected.id.hostId, worktreeId: selected.id.worktreeId,
                                         name: selected.workspaceName, groupName: selected.groupName)
        return target.worktreeId == "global-floating-terminal" ? nil : target
    }
    public var selected: SessionEntry? { entries.indices.contains(row) ? entries[row] : nil }
    public mutating func selectGroup(_ id: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groupIndex = index; workspaceID = nil; search = ""; row = 0
    }
    public mutating func selectWorkspace(_ id: String?) {
        guard id == nil || group?.workspaces.contains(where: { $0.id == id }) == true else { return }
        workspaceID = id; search = ""; row = 0
    }
    public mutating func moveWorkspace(_ offset: Int) {
        guard let group, group.id != SessionGroup.recentID else { return }
        let choices: [String?] = [nil] + group.workspaces.map { Optional($0.id) }
        let index = choices.firstIndex(of: workspaceID) ?? 0
        selectWorkspace(choices[(index + offset % choices.count + choices.count) % choices.count])
    }
    public mutating func moveGroup(_ offset: Int) {
        guard !groups.isEmpty else { return }
        let index = (groupIndex + offset % groups.count + groups.count) % groups.count
        selectGroup(groups[index].id)
    }
    public mutating func moveRow(_ offset: Int) { row = max(0, min(row + offset, entries.count - 1)) }
    public mutating func select(_ id: OrcaSessionTarget) {
        if let index = entries.firstIndex(where: { $0.id == id }) { row = index }
    }

    public mutating func refresh(_ incoming: [SessionGroup]) {
        guard !groups.isEmpty else { self = SessionSelection(groups: incoming); return }
        let oldGroup = group
        let oldSelected = selected
        var allLive: [OrcaSessionTarget: SessionEntry] = [:]
        for entry in incoming.flatMap(\.entries) { allLive[entry.id] = entry }
        var merged: [SessionGroup] = []
        for old in groups {
            guard let fresh = incoming.first(where: { $0.id == old.id }) else {
                if old.id == oldGroup?.id, var selected = oldSelected {
                    selected.isAvailable = false
                    merged.append(SessionGroup(id: old.id, name: old.name, entries: [selected], workspaceNames: old.workspaceNames, workspaceTargets: old.workspaceTargets))
                }
                continue
            }
            var seen = Set<OrcaSessionTarget>()
            var items: [SessionEntry] = []
            for entry in old.entries {
                let updated = fresh.entries.first { $0.id == entry.id }
                    ?? (old.id == SessionGroup.recentID ? allLive[entry.id] : nil)
                if let updated { items.append(updated); seen.insert(updated.id) }
                else if old.id == oldGroup?.id && entry.id == oldSelected?.id {
                    var missing = entry; missing.isAvailable = false
                    items.append(missing); seen.insert(missing.id)
                }
            }
            items += fresh.entries.filter { seen.insert($0.id).inserted }
            merged.append(SessionGroup(id: fresh.id, name: fresh.name, entries: items, workspaceNames: fresh.workspaceNames, workspaceTargets: fresh.workspaceTargets))
        }
        merged += incoming.filter { fresh in !merged.contains { $0.id == fresh.id } }
        groups = merged
        groupIndex = groups.firstIndex { $0.id == oldGroup?.id } ?? 0
        if let workspaceID, group?.workspaces.contains(where: { $0.id == workspaceID }) != true { self.workspaceID = nil }
        row = oldSelected.flatMap { selected in entries.firstIndex { $0.id == selected.id } } ?? 0
    }
}

public enum SessionSelectionCommand: Equatable, Sendable {
    case group(Int), workspace(Int), row(Int), confirm, cancel
}

public struct SessionSelectionInput {
    private var direction: SessionSelectionCommand?
    private var nextRepeat = 0.0
    public init() {}

    public mutating func handle(_ event: PadEvent, at time: Double) -> SessionSelectionCommand? {
        switch event {
        case .tap(let button), .holdBegan(let button):
            switch button {
            case .a: return .confirm
            case .b, .menu: return .cancel
            case .dpadLeft, .l1: return .group(-1)
            case .dpadRight, .r1: return .group(1)
            case .dpadUp: return .row(-1)
            case .dpadDown: return .row(1)
            case .l2: return .workspace(-1)
            case .r2: return .workspace(1)
            default: return nil
            }
        case .stickCentered(.left):
            direction = nil
            return nil
        case .stickMoved(.left, let x, let y):
            guard max(abs(x), abs(y)) >= 0.55 else { direction = nil; return nil }
            let next: SessionSelectionCommand = abs(x) > abs(y) ? .group(x > 0 ? 1 : -1) : .row(y > 0 ? -1 : 1)
            if next != direction { direction = next; nextRepeat = time + 0.4; return next }
            guard time >= nextRepeat else { return nil }
            nextRepeat = time + 0.18
            return next
        default: return nil
        }
    }
}
