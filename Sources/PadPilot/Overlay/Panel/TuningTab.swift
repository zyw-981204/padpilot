import SwiftUI
import PadPilotCore

struct TuningTab: View {
    @ObservedObject var state: AppState
    var onTuneInput: (String, Double) -> Void
    var onSetMouseStick: (Stick) -> Void
    var onOpenConfig: () -> Void
    var onReloadConfig: () -> Void
    var onOpenLog: () -> Void
    var onToggleHUD: () -> Void
    @State private var advancedOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 16) {
                PanelKit.sectionTitle("手感", subtitle: "调整后自动保存，切回其他应用即可试用。")
                slider(title: "鼠标速度", detail: "\(Int(state.liveInput.mouseSpeed)) 像素/秒",
                       value: state.liveInput.mouseSpeed, range: InputConfig.mouseSpeedRange, key: "mouseSpeed")
                slider(title: "滚动速度", detail: String(format: "%.0f", state.liveInput.scrollSpeed),
                       value: state.liveInput.scrollSpeed, range: InputConfig.scrollSpeedRange, key: "scrollSpeed")
                Picker("摇杆分工", selection: Binding(get: { state.liveInput.mouseStick }, set: onSetMouseStick)) {
                    Text("左鼠标 · 右滚动").tag(Stick.left)
                    Text("左滚动 · 右鼠标").tag(Stick.right)
                }
                .pickerStyle(.segmented).accessibilityLabel("摇杆分工")
            }
            .panelCard()

            VStack(alignment: .leading, spacing: 7) {
                Toggle("显示会话状态浮层", isOn: Binding(get: { state.hudEnabled }, set: { _ in onToggleHUD() }))
                    .toggleStyle(.switch)
                Text("在屏幕角落查看任务状态。只有提供状态标记的终端会话才能被识别。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .panelCard()

            Disclosure(title: "高级设置", hint: "精细手感、动作菜单与诊断", open: $advancedOpen) {
                VStack(alignment: .leading, spacing: 16) {
                    slider(title: "鼠标加速曲线", detail: String(format: "%.2f", state.liveInput.mouseCurve),
                           value: state.liveInput.mouseCurve, range: InputConfig.mouseCurveRange, key: "mouseCurve")
                    slider(title: "菜单选择等待", detail: "\(state.liveInput.selectDwellMs) 毫秒",
                           value: Double(state.liveInput.selectDwellMs), range: InputConfig.selectDwellMsRange, key: "selectDwellMs")
                    slider(title: "提示停留时间", detail: "\(state.liveOSD.toastMs) 毫秒",
                           value: Double(state.liveOSD.toastMs), range: OSDConfig.toastMsRange, key: "toastMs")
                    Divider()
                    Text("动作菜单").font(.headline)
                    Text(actionMenuSummary).font(.subheadline).foregroundStyle(.secondary)
                    Divider()
                    HStack {
                        Button("编辑配置文件", action: onOpenConfig)
                        Button("重新加载", action: onReloadConfig)
                        Button("查看日志", action: onOpenLog)
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    private var actionMenuSummary: String {
        state.config.menus.keys.sorted()
            .filter { $0 != "windows" && !Config.builtinMenus.contains($0) }
            .flatMap { state.config.menus[$0] ?? [] }
            .map(\.label).joined(separator: " · ")
    }

    private func slider(title: String, detail: String, value: Double,
                        range: ClosedRange<Double>, key: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: { onTuneInput(key, $0) }), in: range)
                .accessibilityLabel(title)
        }
    }
}
