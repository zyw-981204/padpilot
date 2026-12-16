import SwiftUI
import PadPilotCore

/// 面板里三个 Tab 共用的小零件。放一处，免得每个 Tab 各画一套。
enum PanelKit {

    static func sectionTitle(_ title: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: .bold))
            if let subtitle {
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    static func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.25)))
            .foregroundStyle(color)
    }

    static func labeled<Content: View>(_ title: String,
                                       @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            content()
        }
    }
}

extension View {
    /// 统一的卡片底：面板里所有成块的内容都套这个，视觉节奏才一致
    func panelCard() -> some View {
        self
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
    }
}

/// 可折叠区块。低频功能（扫描、录制）默认收起来，
/// 需要时点开 —— 这是把面板从「一屏全展开」拉回可读的主要手段。
struct Disclosure<Content: View>: View {
    let title: String
    let hint: String?
    /// 必须写全 SwiftUI.Binding —— PadPilotCore 里也有个叫 Binding 的类型（按键的三种手势），
    /// 只写 @Binding 会撞名
    @SwiftUI.Binding var open: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(title).font(.system(size: 12, weight: .semibold))
                    if let hint, !open {
                        Text(hint).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open { content() }
        }
        .panelCard()
    }
}
