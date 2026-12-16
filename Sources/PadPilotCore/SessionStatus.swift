import Foundation

/// 一个目标当前的忙闲。
public enum SessionActivity: String, Equatable, Sendable {
    /// 正在跑（标题开头是转圈字符）
    case running
    /// 空闲 —— agent 会话还在，但在等你
    case idle
    /// 没有状态标记：普通 app，或者这个终端里压根没跑 agent
    case plain
    /// 目标现在找不到（app 没开 / tab 关了）
    case gone
}

/// 从窗口标题判断忙闲。
///
/// 【为什么可行】Claude Code 这类 agent 跑在终端里时，会把状态写进终端标题的**第一个字符**：
/// 空闲是 `✳`，运行中是 `◐ ◓ ◑ ◒` 这样循环。
/// `TitleNormalizer` 一直在剥掉它 —— 那是为了让正则不失配，但也把这个信号扔了。
/// 这里把它捡回来：不用装任何东西、不用 hook，就能知道哪个会话在跑、哪个在等你。
public enum SessionStatus {

    /// 转圈字符。各家 CLI 用的不一样，常见的几套都收进来。
    static func isRunningGlyph(_ c: Character) -> Bool {
        if runningGlyphs.contains(c) { return true }
        // 盲文点阵（U+2800–U+28FF）是最常见的一类 spinner，整段都算
        guard let scalar = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        return (0x2800...0x28FF).contains(Int(scalar.value))
    }

    private static let runningGlyphs: Set<Character> = [
        "◐", "◓", "◑", "◒",          // 半圆循环（Claude Code）
        "◴", "◷", "◶", "◵",          // 钟面循环
        "◜", "◝", "◞", "◟",          // 弧线循环
        "▖", "▘", "▝", "▗",          // 方块循环
        "⣾", "⣽", "⣻", "⢿", "⡿", "⣟", "⣯", "⣷",
    ]

    /// 空闲标记。Claude Code 空闲时是 `✳`，同族的星形符号一并认。
    private static let idleGlyphs: Set<Character> = [
        "✳", "✴", "✱", "✲", "✽", "✻", "❋", "✦", "●",
    ]

    /// 判断一个标题反映的忙闲。
    /// 认不出来的开头字符一律当 `.plain` —— 宁可少报，不要瞎猜。
    public static func activity(ofTitle title: String?) -> SessionActivity {
        guard let title else { return .plain }
        guard let first = title.trimmingCharacters(in: .whitespaces).first else { return .plain }
        if isRunningGlyph(first) { return .running }
        if idleGlyphs.contains(first) { return .idle }
        return .plain
    }
}

/// HUD 里显示的一行。
public struct SessionSnapshot: Equatable, Sendable {
    public let label: String
    public let activity: SessionActivity
    /// 进入当前状态的时刻（秒）。用来显示「跑了多久 / 等了多久」。
    public let since: Double
    /// 刚从「在跑」变成「空闲」，而且你还没过去看 —— 这才是真正要提醒的事件。
    public let justFinished: Bool

    public init(label: String, activity: SessionActivity, since: Double, justFinished: Bool) {
        self.label = label
        self.activity = activity
        self.since = since
        self.justFinished = justFinished
    }
}

/// 跨轮次维护每个目标的状态与计时。纯逻辑，时间由调用方传进来。
///
/// 单看一轮观测只知道「现在忙不忙」；要回答「刚跑完的是哪个」「跑了多久了」，
/// 必须记住上一轮。这个记忆放在这里，而不是散在 UI 里。
public final class SessionTracker {

    private struct Entry {
        var activity: SessionActivity
        var since: Double
        var justFinished: Bool
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// 喂一轮观测，拿回当前快照。顺序跟传进来的一致。
    /// 观测里没出现的 label 会被忘掉（从队列里删掉的项不该继续占着记忆）。
    @discardableResult
    public func update(_ observations: [(label: String, activity: SessionActivity)],
                       now: Double) -> [SessionSnapshot] {
        var next: [String: Entry] = [:]
        var out: [SessionSnapshot] = []

        for (label, activity) in observations {
            let previous = entries[label]
            var entry: Entry

            if let previous, previous.activity == activity {
                // 状态没变：计时继续，不要重置 —— 否则「跑了多久」永远是 0
                entry = previous
            } else {
                let finished = previous?.activity == .running && activity == .idle
                entry = Entry(activity: activity, since: now, justFinished: finished)
            }
            // 「刚跑完」是粘性的，要一直亮到你过去看了为止
            if let previous, previous.justFinished, activity == .idle {
                entry.justFinished = true
            }

            next[label] = entry
            out.append(SessionSnapshot(label: label, activity: entry.activity,
                                       since: entry.since, justFinished: entry.justFinished))
        }

        entries = next
        return out
    }

    /// 你已经过去看过了，把「刚跑完」的标记摘掉。
    public func acknowledge(label: String) {
        entries[label]?.justFinished = false
    }

    /// 有几个在等你（刚跑完且还没去看）
    public func unattendedCount() -> Int {
        entries.values.filter(\.justFinished).count
    }

    /// 在等你的那些 label，**最近跑完的排最前** —— 按 Select 时先跳最新的那个
    public func finishedLabelsNewestFirst() -> [String] {
        entries.filter { $0.value.justFinished }
            .sorted { $0.value.since > $1.value.since }
            .map(\.key)
    }
}
