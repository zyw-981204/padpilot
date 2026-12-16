import SwiftUI
import PadPilotCore

/// 雷达菜单的视图模型。视图只创建一次，靠它驱动更新，
/// 避免每次选中项变化都重建 NSHostingView。
final class RadialModel: ObservableObject {
    @Published var items: [MenuItem] = []
    @Published var selection: Int?
    /// 「你现在就在这一项」。与 selection 是两回事：
    /// selection 是你正在指向哪，currentIndex 是你现在人在哪。
    @Published var currentIndex: Int?
    /// 已失效的项（窗口/tab 已经不在了）。提前标出来，别等选了才发现。
    @Published var staleIndices: Set<Int> = []
}

/// 雷达菜单。按菜单实际项数均分圆周（6 项就是 60° 一格，不硬套八方向）。
/// 视觉按「躺在沙发上看远处大屏」来定：大字号、强对比、背景压暗。
struct RadialMenuView: View {
    @ObservedObject var model: RadialModel

    private let radius: CGFloat = 205
    private let canvas: CGFloat = 680

    var body: some View {
        ZStack {
            scrim
            centerHub
            ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
                itemCard(item,
                         isSelected: model.selection == index,
                         isCurrent: model.currentIndex == index,
                         isStale: model.staleIndices.contains(index))
                    .offset(offset(for: index, count: model.items.count))
            }
        }
        .frame(width: canvas, height: canvas)
    }

    /// 径向压暗。菜单永远落在一个受控的暗底上，不受下方 app 明暗影响。
    private var scrim: some View {
        RadialGradient(
            colors: [.black.opacity(0.62), .black.opacity(0.42), .black.opacity(0)],
            center: .center, startRadius: 40, endRadius: canvas / 2)
        .frame(width: canvas, height: canvas)
        .allowsHitTesting(false)
    }

    private var centerHub: some View {
        let hasSelection = model.selection != nil
        return ZStack {
            Circle()
                .fill(.black.opacity(0.72))
                .frame(width: 136, height: 136)
            Circle()
                .strokeBorder(hasSelection ? Color.accent.opacity(0.8) : .white.opacity(0.16),
                              lineWidth: hasSelection ? 2 : 1)
                .frame(width: 136, height: 136)
            VStack(spacing: 2) {
                if hasSelection {
                    Text("松开").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                    Text("执行").font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                    Text("B 取消").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
                        .padding(.top, 3)
                } else {
                    Text("推摇杆").font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("选择").font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.38))
                }
            }
        }
    }

    private func itemCard(_ item: MenuItem, isSelected: Bool, isCurrent: Bool,
                          isStale: Bool) -> some View {
        VStack(spacing: 4) {
            if isStale {
                Text("已失效")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isSelected ? .black.opacity(0.7) : .orange)
            } else if isCurrent {
                // 「你现在人在这」。用小点而不是改配色，免得跟「你正指向这」抢视觉
                HStack(spacing: 4) {
                    Circle()
                        .fill(isSelected ? Color.black.opacity(0.75) : Color.accent)
                        .frame(width: 5, height: 5)
                    Text("当前")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSelected ? .black.opacity(0.75) : Color.accent)
                }
            }
            Text(item.label)
                .font(.system(size: isSelected ? 23 : 19,
                              weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? .black : .white.opacity(isStale ? 0.42 : 0.92))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(width: 162)
        .padding(.vertical, 13)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                // 选中用高饱和强调色，在明暗背景上都跳得出来；纯白在浅色背景上会糊
                .fill(isSelected ? (isStale ? Color.orange : Color.accent)
                                 : Color.black.opacity(isStale ? 0.55 : 0.80))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    isSelected ? .white.opacity(0.9)
                               : (isCurrent ? Color.accent.opacity(0.55) : .white.opacity(0.16)),
                    lineWidth: isSelected ? 2.5 : (isCurrent ? 1.8 : 1))
        )
        .shadow(color: .black.opacity(isSelected ? 0.55 : 0.4),
                radius: isSelected ? 20 : 10, y: 4)
        .scaleEffect(isSelected ? 1.12 : 1.0)
        .animation(.spring(response: 0.15, dampingFraction: 0.7), value: isSelected)
    }

    /// 正上方为第 0 项，顺时针排布 —— 与 RadialGeometry.sector 的角度约定一致
    private func offset(for index: Int, count: Int) -> CGSize {
        let degrees = RadialGeometry.angle(forItem: index, count: count)
        let radians = degrees * .pi / 180
        return CGSize(width: radius * sin(radians),
                      height: -radius * cos(radians))   // SwiftUI y 轴向下，取负
    }
}

extension Color {
    /// 选中态的强调色。选高饱和青绿：在深色终端和浅色网页上都够跳。
    static let accent = Color(red: 0.35, green: 0.92, blue: 0.66)
}

/// 切换结果提示。宽度由外层按文字实际尺寸算好后给定，这里不再自己撑开。
struct ToastView: View {
    let text: String
    let kind: Kind

    /// 字号要和 OverlayController 量宽度时用的保持一致，否则算出来的框会不准
    static let fontSize: CGFloat = 22
    static let horizontalPadding: CGFloat = 26
    static let verticalPadding: CGFloat = 16
    static let dotWidth: CGFloat = 10
    static let dotSpacing: CGFloat = 12
    static let maxTextWidth: CGFloat = 720

    enum Kind { case success, degraded, failure
        var tint: Color {
            switch self {
            case .success:  return .accent
            case .degraded: return .orange
            case .failure:  return Color(red: 1.0, green: 0.42, blue: 0.42)
            }
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.dotSpacing) {
            Circle().fill(kind.tint)
                .frame(width: Self.dotWidth, height: Self.dotWidth)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(text)
                .font(.system(size: Self.fontSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, Self.verticalPadding)
        .background(Capsule().fill(.black.opacity(0.85)))
        .overlay(Capsule().strokeBorder(kind.tint.opacity(0.35), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 6)
    }

    /// 按文字实际尺寸算出这个提示需要多大。外层据此把面板缩到刚好包住内容。
    static func fittingSize(for text: String) -> NSSize {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        let textWidth = min(ceil(bounds.width), maxTextWidth)
        let textHeight = ceil(bounds.height)
        return NSSize(
            width: textWidth + dotWidth + dotSpacing + horizontalPadding * 2 + 2,
            height: max(textHeight, font.capHeight) + verticalPadding * 2 + 2)
    }
}
