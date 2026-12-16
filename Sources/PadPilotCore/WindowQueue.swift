import Foundation

/// 「把当前窗口塞进巡逻队列」这一下到底该怎么落地。
///
/// 抽成纯函数是因为这里的判断全是边界情况：重复、满了、满了但有死项。
/// 系统那一侧（谁是最前窗口、谁还活着）不掺进来，这样四种结果都能单测。
public enum WindowQueue {

    public enum Plan: Equatable, Sendable {
        /// 追加到末尾，返回落在第几项（1 起数）
        case append(slot: Int)
        /// 已经在队列里了，别重复加
        case duplicate(slot: Int)
        /// 满了，但第 slot 项已经失效，顶掉它
        case replaceStale(slot: Int, oldLabel: String)
        /// 满了且全都有效，只能拒绝
        case full
    }

    /// - Parameters:
    ///   - existing: 当前队列
    ///   - staleSlots: 已失效项的槽位（1 起数）
    ///   - incoming: 想加进去的目标
    ///   - capacity: 队列上限
    public static func plan(existing: [WindowTarget],
                            staleSlots: Set<Int>,
                            incoming: WindowTarget,
                            capacity: Int) -> Plan {
        if let i = existing.firstIndex(where: { isSameTarget($0, incoming) }) {
            return .duplicate(slot: i + 1)
        }
        if existing.count < capacity {
            return .append(slot: existing.count + 1)
        }
        // 满了：优先顶掉最靠前的那个死项 —— 总数不变，其它项下标一个都不动，
        // 位置记忆因此得以保住。踢掉「最老的一项」那种做法会打乱肌肉记忆，不采用。
        if let slot = staleSlots.sorted().first(where: { existing.indices.contains($0 - 1) }) {
            return .replaceStale(slot: slot, oldLabel: existing[slot - 1].label)
        }
        return .full
    }

    /// 比对的是寻址用的 app + 正则，**不是 label**。
    /// label 里带窗口标题前几个字，spinner 一转就变，拿它去重会漏判。
    public static func isSameTarget(_ a: WindowTarget, _ b: WindowTarget) -> Bool {
        a.app == b.app
            && a.titlePattern == b.titlePattern
            && a.tabPattern == b.tabPattern
            && a.orca == b.orca
    }
}
