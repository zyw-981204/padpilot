import SwiftUI
import PadPilotCore

/// 日常切换放在首页，按键与低频设置单独呈现。
struct ControlPanelView: View {
    @ObservedObject var state: AppState

    var onReloadConfig: () -> Void
    var onOpenConfig: () -> Void
    var onPreviewRadial: () -> Void
    var onOpenLog: () -> Void
    var onStartRecording: () -> Void
    var onCancelRecording: () -> Void
    var onSaveRecording: () -> Void
    var onScan: () -> Void
    var onQuickSelect: () -> Void
    var onSaveTarget: (DiscoveredTarget, TargetPickerMode, String) -> Bool
    var onActivateTarget: (WindowTarget) -> Void
    var onRemoveMenuItem: (Int) -> Void
    var onRecorderKindChanged: (AppState.ActionKind) -> Void
    var onTuneInput: (String, Double) -> Void
    var onSetMouseStick: (Stick) -> Void
    var onRefreshHealth: () -> Void
    var onToggleHUD: () -> Void

    enum Tab: String, CaseIterable {
        case keys = "按键"
        case tuning = "手感与其他"
    }

    @State private var tab: Tab = .keys
    @State private var settingsOpen = false

    var body: some View {
        VStack(spacing: 0) {
            statusStrip
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error = state.configError { errorBanner(error) }
                    QueueTab(state: state, onScan: onScan, onQuickSelect: onQuickSelect, onSaveTarget: onSaveTarget,
                             onActivateTarget: onActivateTarget, onRemoveMenuItem: onRemoveMenuItem,
                             onRefreshHealth: onRefreshHealth, onPreviewRadial: onPreviewRadial)
                }
                .padding(20)
            }
        }
        .frame(minWidth: 660, minHeight: 500)
        .sheet(isPresented: $settingsOpen) {
            VStack(spacing: 16) {
                HStack {
                    Text("设置").font(.title2.bold())
                    Spacer()
                    Button("完成") { settingsOpen = false }.keyboardShortcut(.cancelAction)
                }
                tabPicker
                ScrollView {
                    switch tab {
                    case .keys:
                        KeysTab(state: state, onStartRecording: onStartRecording,
                                onCancelRecording: onCancelRecording, onSaveRecording: onSaveRecording,
                                onRecorderKindChanged: onRecorderKindChanged)
                    case .tuning:
                        TuningTab(state: state, onTuneInput: onTuneInput,
                                  onSetMouseStick: onSetMouseStick, onOpenConfig: onOpenConfig,
                                  onReloadConfig: onReloadConfig, onOpenLog: onOpenLog,
                                  onToggleHUD: onToggleHUD)
                    }
                }
            }
            .padding(24).frame(width: 700, height: 580)
        }
    }

    // MARK: - 常驻状态条

    private var statusStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: state.padConnected ? "gamecontroller.fill" : "gamecontroller")
                .font(.title2)
                .foregroundStyle(state.padConnected ? Color.accent : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("PadPilot").font(.headline)
                Text(state.padConnected ? (state.padName ?? "手柄已连接") : "连接手柄后即可使用")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Label(state.padConnected ? "已连接" : "未连接",
                  systemImage: state.padConnected ? "checkmark.circle.fill" : "circle")
                .font(.subheadline)
                .foregroundStyle(state.padConnected ? Color.accent : .secondary)
            Button { settingsOpen = true } label: {
                Label("设置", systemImage: "gearshape")
            }
            .buttonStyle(.bordered)
        }
        .padding(20)
    }

    // MARK: - Tab 切换

    private var tabPicker: some View {
        Picker("", selection: $tab) {
            ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 300)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("配置有误，正在沿用上一份可用配置").font(.system(size: 13, weight: .semibold))
                Text(message).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }
}
