import Foundation

public enum QuickSwitcherPage: String, CaseIterable, Sendable {
    case applications, sessions
}

public enum QuickSwitcherCommand: Equatable, Sendable {
    case page(Int), group(Int), workspace(Int), row(Int), confirm, cancel, create
}

public struct QuickSwitcherInput {
    private var sessionInput = SessionSelectionInput()
    public init() {}
    public mutating func handle(_ event: PadEvent, at time: Double) -> QuickSwitcherCommand? {
        switch event {
        case .tap(let button), .holdBegan(let button):
            switch button {
            case .l1: return .page(-1)
            case .r1: return .page(1)
            case .y: return .create
            default: break
            }
        default: break
        }
        guard let command = sessionInput.handle(event, at: time) else { return nil }
        switch command {
        case .group(let n): return .group(n)
        case .workspace(let n): return .workspace(n)
        case .row(let n): return .row(n)
        case .confirm: return .confirm
        case .cancel: return .cancel
        }
    }
}

public struct QuickApplicationEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let target: WindowTarget
    public var isAvailable: Bool
    public init(id: String, name: String, detail: String, target: WindowTarget, isAvailable: Bool = true) {
        self.id = id; self.name = name; self.detail = detail; self.target = target; self.isAvailable = isAvailable
    }
}

public struct QuickApplicationSelection: Equatable, Sendable {
    private var items: [QuickApplicationEntry] = []
    private var selectedID: String?
    public var search = "" { didSet { selectedID = entries.first?.id } }
    public init() {}
    public var entries: [QuickApplicationEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? items : items.filter { "\($0.name) \($0.detail)".localizedCaseInsensitiveContains(query) }
    }
    public var selected: QuickApplicationEntry? { entries.first { $0.id == selectedID } }
    public mutating func select(_ id: String) {
        if entries.contains(where: { $0.id == id }) { selectedID = id }
    }
    public mutating func moveRow(_ offset: Int) {
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.id == selectedID } ?? 0
        selectedID = entries[max(0, min(entries.count - 1, index + offset))].id
    }
    public mutating func refresh(_ incoming: [QuickApplicationEntry]) {
        let oldSelected = selected
        var seen = Set<String>()
        var merged: [QuickApplicationEntry] = []
        for old in items {
            if let fresh = incoming.first(where: { $0.id == old.id }), seen.insert(fresh.id).inserted {
                merged.append(fresh)
            } else if old.id == oldSelected?.id, seen.insert(old.id).inserted {
                var missing = old; missing.isAvailable = false; merged.append(missing)
            }
        }
        merged += incoming.filter { seen.insert($0.id).inserted }
        items = merged
        if oldSelected == nil { selectedID = entries.first?.id }
    }
}
