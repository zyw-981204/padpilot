import SwiftUI
import PadPilotCore

/// 会话状态 HUD 的内容。刻意做得很窄很淡 —— 它要常驻在屏幕角上，
/// 是用余光扫的东西，不是用来读的。
struct SessionHUDView: View {
    let snapshots: [SessionSnapshot]
    /// 当前所在目标的 label，用来标出「你在这」
    let current: String?
    /// 由外部按秒推进，驱动时长文字刷新（不然只有轮询时才更新）
    let now: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if snapshots.isEmpty {
                Text("队列是空的").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                ForEach(snapshots, id: \.label) { row($0) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        // 0.72 太透，底下窗口的标签栏会透上来把字糊掉 —— 这东西是用余光扫的，
        // 看不清就等于没有。压到 0.90 并加一层描边把它从背景里拉出来。
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.black.opacity(0.90))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)))
    }

    private func row(_ s: SessionSnapshot) -> some View {
        HStack(spacing: 8) {
            Text(glyph(s.activity))
                .font(.system(size: 11))
                .frame(width: 14)
                .foregroundStyle(tint(s))

            Text(s.label)
                .font(.system(size: 12, weight: s.justFinished ? .semibold : .regular))
                .foregroundStyle(s.activity == .gone ? Color.white.opacity(0.45) : Color.white)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .leading)

            Spacer(minLength: 6)

            Text(trailing(s))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(tint(s).opacity(0.9))

            // 「你在这」的指示，省得 HUD 和实际位置对不上
            Text(current == s.label ? "◀" : " ")
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    private func glyph(_ a: SessionActivity) -> String {
        switch a {
        case .running: return "●"
        case .idle:    return "○"
        case .plain:   return "·"
        case .gone:    return "×"
        }
    }

    private func tint(_ s: SessionSnapshot) -> Color {
        if s.justFinished { return .green }
        switch s.activity {
        case .running: return .orange
        case .idle:    return .white.opacity(0.55)
        case .plain:   return .white.opacity(0.35)
        case .gone:    return .red.opacity(0.7)
        }
    }

    private func trailing(_ s: SessionSnapshot) -> String {
        if s.activity == .gone { return "已失效" }
        if s.justFinished { return "跑完了 \(elapsed(s))" }
        switch s.activity {
        case .running: return elapsed(s)
        case .idle:    return "空闲"
        default:       return ""
        }
    }

    private func elapsed(_ s: SessionSnapshot) -> String {
        let seconds = max(0, Int(now - s.since))
        if seconds < 60 { return "\(seconds)s" }
        let m = seconds / 60, sec = seconds % 60
        if m < 60 { return String(format: "%d:%02d", m, sec) }
        return String(format: "%dh%02dm", m / 60, m % 60)
    }
}
