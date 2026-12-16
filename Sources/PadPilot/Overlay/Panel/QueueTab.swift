import SwiftUI
import AppKit
import PadPilotCore

struct QueueTab: View {
    @ObservedObject var state: AppState
    var onScan: () -> Void
    var onQuickSelect: () -> Void
    var onSaveTarget: (DiscoveredTarget, TargetPickerMode, String) -> Bool
    var onActivateTarget: (WindowTarget) -> Void
    var onRemoveMenuItem: (Int) -> Void
    var onRefreshHealth: () -> Void
    var onPreviewRadial: () -> Void

    @State private var picker: TargetPickerMode?

    private struct Row: Identifiable {
        struct ID: Hashable {
            let target: WindowTarget
            let occurrence: Int
        }
        let id: ID
        let slot: Int
        let target: WindowTarget
    }

    private var rows: [Row] {
        var occurrences: [WindowTarget: Int] = [:]
        return (state.config.menus["windows"] ?? []).enumerated().compactMap { index, item in
            guard case .activateWindow(let target) = item.action else { return nil }
            let occurrence = occurrences[target, default: 0]
            occurrences[target] = occurrence + 1
            return Row(id: .init(target: target, occurrence: occurrence), slot: index + 1, target: target)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("我的会话").font(.title3.bold())
                    Text("固定常用会话，坐远一点也能继续处理任务。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("快速切换", action: onQuickSelect)
                    .buttonStyle(.borderedProminent)
                Button { picker = .add } label: {
                    Label("从 Orca 添加", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .disabled(rows.count >= Config.maxMenuItems)
            }

            if let feedback = state.targetFeedback {
                Label(feedback, systemImage: state.targetFeedbackFailed ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(state.targetFeedbackFailed ? .orange : .secondary)
                    .textSelection(.enabled)
            }
            if let error = state.scanMessage {
                Text(error).font(.subheadline).foregroundStyle(.orange)
            }

            if rows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "macwindow.on.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                    Text("先添加一个 AI 会话").font(.headline)
                    Text("从 Orca 选择会话，也可以添加其他窗口或应用。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("选择会话") { picker = .add }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 36)
            } else {
                VStack(spacing: 10) {
                    ForEach(rows) { row in targetRow(row) }
                }
            }

            HStack {
                Text("\(rows.count) / \(Config.maxMenuItems) 个目标")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("刷新状态", action: onRefreshHealth).buttonStyle(.link)
            }
            Divider()
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "gamecontroller").foregroundStyle(.secondary)
                Text("点击「快速切换」可浏览全部 Orca 会话。\n\(state.buttonName(.l1)) / \(state.buttonName(.r1)) 切换收藏，长按 \(state.buttonName(.l1)) 快速切换。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("收藏雷达菜单", action: onPreviewRadial).buttonStyle(.link)
            }
        }
        .sheet(item: $picker) { mode in
            WindowPickerView(state: state, mode: mode, onScan: onScan) { candidate, name in
                guard onSaveTarget(candidate, mode, name) else { return false }
                picker = nil
                return true
            }
        }
        .onAppear(perform: onRefreshHealth)
    }

    private func targetRow(_ row: Row) -> some View {
        let health = state.windowsHealth.indices.contains(row.slot - 1)
            ? state.windowsHealth[row.slot - 1] : .appOnly
        let appName = NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.target.app)
            .map { FileManager.default.displayName(atPath: $0.path) }
            .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 } ?? row.target.label
        let specific = row.target.titlePattern != nil || row.target.tabPattern != nil
        let isOrca = row.target.orca != nil
        return HStack(spacing: 12) {
            Image(systemName: isOrca ? "terminal" : specific ? "macwindow" : "app")
                .font(.title2).foregroundStyle(.secondary).frame(width: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(row.target.label).font(.headline).lineLimit(2)
                    if state.currentPosition == row.target.label {
                        Text("上次切换").font(.caption2).foregroundStyle(Color.accentColor)
                    }
                }
                Text(isOrca ? "Orca 会话" : specific ? "\(appName) · \(row.target.tabPattern == nil ? "指定窗口" : "指定标签页")" : "应用快捷方式")
                    .font(.caption).foregroundStyle(.secondary)
                if health != .ready {
                    Text(isOrca ? (state.isLoadingOrca ? "正在检查会话…" : state.orcaError ?? "会话暂不可用，请刷新或重新选择")
                         : statusText(health)).font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            if !isOrca && (health == .appOnly || health == .uninstalled) {
                Button("重新选择") { picker = .replace(slot: row.slot, expected: row.target) }
            } else {
                Button(!isOrca && health == .missing ? "打开应用" : "切换") {
                    let target = !isOrca && health == .missing
                        ? WindowTarget(label: appName, app: row.target.app, titlePattern: nil) : row.target
                    onActivateTarget(target)
                }
            }
            Menu {
                Button("重新选择目标…") { picker = .replace(slot: row.slot, expected: row.target) }
                Button("移除", role: .destructive) { onRemoveMenuItem(row.slot) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 16)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("\(row.target.label)的更多操作")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.06)))
    }

    private func statusText(_ health: WindowResolver.Availability) -> String {
        switch health {
        case .ready: return "可切换"
        case .missing: return "应用未打开"
        case .appOnly: return "原窗口可能已关闭或改名，请重新选择"
        case .uninstalled: return "应用未安装，请选择其他目标"
        }
    }
}
