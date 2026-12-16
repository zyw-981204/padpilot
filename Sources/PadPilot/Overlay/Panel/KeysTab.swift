import SwiftUI
import PadPilotCore

/// 「按键」Tab —— 手柄通不通、每个键绑了什么，以及改绑定。
/// 录制器默认收起：它是配置期才用一次的东西，平时只想查表。
struct KeysTab: View {
    @ObservedObject var state: AppState

    var onStartRecording: () -> Void
    var onCancelRecording: () -> Void
    var onSaveRecording: () -> Void
    var onRecorderKindChanged: (AppState.ActionKind) -> Void

    @State private var recorderOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            liveKeysCard
            recorderCard
            bindingsCard
        }
        // 录制一旦开始就自动展开，否则用户按了手柄却看不到进度
        .onChange(of: state.recorder) {
            if state.recorder != .idle { recorderOpen = true }
        }
    }

    // MARK: - 实时按键指示

    private var liveKeysCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 10)).foregroundStyle(.orange)
                Text("按键会在这里亮起。面板打开时暂停执行快捷键，切回其他应用后恢复。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8),
                      spacing: 6) {
                ForEach(PadButton.displayOrder, id: \.self) { liveKey($0) }
            }
        }
        .panelCard()
    }

    private func liveKey(_ button: PadButton) -> some View {
        let recent = state.recentlyPressed[button]
            .map { Date().timeIntervalSince($0) < 0.45 } ?? false
        return Text(state.buttonName(button))
            .font(.system(size: 10, weight: recent ? .bold : .regular))
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(recent ? Color.accent : Color.secondary.opacity(0.12)))
            .foregroundStyle(recent ? .black : .primary)
            .animation(.easeOut(duration: 0.12), value: recent)
    }

    // MARK: - 按键映射表

    private var bindingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelKit.sectionTitle("按键映射", subtitle: "每个键都能独立绑短按 / 长按 / 双击，互不影响")
            VStack(spacing: 0) {
                HStack {
                    Text("按键").frame(width: 96, alignment: .leading)
                    Text("短按").frame(maxWidth: .infinity, alignment: .leading)
                    Text("长按").frame(maxWidth: .infinity, alignment: .leading)
                    Text("双击").frame(width: 110, alignment: .leading)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)

                ForEach(PadButton.displayOrder.filter { state.config.bindings[$0] != nil },
                        id: \.self) { button in
                    let binding = state.config.bindings[button]!
                    HStack {
                        Text(state.buttonName(button))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 96, alignment: .leading)
                        cell(binding.tap)
                        cell(binding.hold)
                        Text(binding.doubleTap.map(ActionDescription.text) ?? "—")
                            .font(.system(size: 11))
                            .foregroundStyle(binding.doubleTap == nil ? .secondary : .primary)
                            .frame(width: 110, alignment: .leading)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.05))
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        }
    }

    private func cell(_ action: Action?) -> some View {
        Text(action.map(ActionDescription.text) ?? "—")
            .font(.system(size: 11))
            .foregroundStyle(action == nil ? .secondary : .primary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 录制绑定（低频，默认收起）

    private var recorderCard: some View {
        Disclosure(title: "录制新绑定",
                   hint: "按一下手柄的键，再选它要做什么 —— 不用手写配置文件",
                   open: $recorderOpen) {
            VStack(alignment: .leading, spacing: 14) {
                switch state.recorder {
                case .idle:
                    HStack {
                        Button("开始录制") { onStartRecording() }
                        Text("保存后立即生效")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                case .waitingButton:
                    stepPrompt(step: 1, text: "请按一下手柄上你想绑定的键")
                    Button("取消", action: onCancelRecording)
                case .configuring(let button):
                    configuring(button)
                case .captured(let button, let hotkey):
                    captured(button, hotkey)
                }
                if let message = state.recorderMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(message.hasPrefix("已保存") ? Color.accent : .orange)
                }
            }
        }
    }

    @ViewBuilder
    private func configuring(_ button: PadButton) -> some View {
        stepDone(text: "手柄键：\(state.buttonName(button))")
        gesturePicker
        kindPicker
        switch state.recorderActionKind {
        case .key:
            stepPrompt(step: 2, text: "现在按一下键盘上的目标键")
            Text("组合键直接按（⌘⇧P 这种）；Fn、Control 这类修饰键**单独按一下再松开**就能录到")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        case .radial:
            menuPicker
            Button("保存") { onSaveRecording() }
        case .cycle:
            cycleDirPicker
            Button("保存") { onSaveRecording() }
        case .back, .panel, .click, .quickSelect:
            Text(kindHint).font(.system(size: 11)).foregroundStyle(.secondary)
            Button("保存") { onSaveRecording() }
        }
        Button("取消", action: onCancelRecording)
    }

    @ViewBuilder
    private func captured(_ button: PadButton, _ hotkey: Hotkey) -> some View {
        stepDone(text: "手柄键：\(state.buttonName(button))")
        stepDone(text: "键盘键：\(Keycodes.describe(hotkey))")
        gesturePicker
        sendModePicker
        HStack(spacing: 8) {
            Button("保存") { onSaveRecording() }
            Button("重录", action: onStartRecording)
            Button("取消", action: onCancelRecording)
        }
    }

    private var kindHint: String {
        switch state.recorderActionKind {
        case .back:  return "在最近待过的两个目标之间来回跳"
        case .panel: return "打开这个控制面板"
        case .quickSelect: return "打开按分组和最近使用排列的会话列表"
        case .click: return "发一次鼠标点击。默认已把 L3/R3（摇杆按下）绑成左/右键。"
        default:     return ""
        }
    }

    private var gesturePicker: some View {
        PanelKit.labeled("手柄手势") {
            Picker("", selection: Binding(get: { state.recorderGesture },
                                          set: { state.recorderGesture = $0 })) {
                ForEach(BindingWriter.Gesture.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 210)
        }
    }

    private var kindPicker: some View {
        PanelKit.labeled("绑什么") {
            Picker("", selection: Binding(
                get: { state.recorderActionKind },
                set: { state.recorderActionKind = $0; onRecorderKindChanged($0) })) {
                ForEach(AppState.ActionKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 430)
        }
    }

    private var sendModePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelKit.labeled("发送方式") {
                Picker("", selection: Binding(get: { state.recorderSendMode },
                                              set: { state.recorderSendMode = $0 })) {
                    ForEach(AppState.SendMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 290)
            }
            Text(state.recorderSendMode.hint)
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var menuPicker: some View {
        PanelKit.labeled("打开哪个菜单") {
            Picker("", selection: Binding(get: { state.recorderMenu },
                                          set: { state.recorderMenu = $0 })) {
                ForEach(state.config.menus.keys.sorted(), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(width: 200)
        }
    }

    private var cycleDirPicker: some View {
        PanelKit.labeled("方向") {
            Picker("", selection: Binding(get: { state.recorderCycleNext },
                                          set: { state.recorderCycleNext = $0 })) {
                Text("下一个").tag(true)
                Text("上一个").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 180)
        }
    }

    private func stepPrompt(step: Int, text: String) -> some View {
        HStack(spacing: 8) {
            Text("\(step)").font(.system(size: 11, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accent)).foregroundStyle(.black)
            Text(text).font(.system(size: 13, weight: .medium))
        }
    }

    private func stepDone(text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.accent).frame(width: 20)
            Text(text).font(.system(size: 13))
        }
    }
}
