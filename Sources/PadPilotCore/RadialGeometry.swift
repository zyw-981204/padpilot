import Foundation

/// 雷达菜单的方向几何。
/// 按菜单【实际项数】均分圆周，而不是硬套八方向——
/// 3 项时如果只认八方向，就只有「上/右上/右」可选，手感很怪。
public enum RadialGeometry {

    /// 由摇杆向量求出选中的菜单项下标。未过阈值或项数为 0 时返回 nil。
    /// - Parameters:
    ///   - x: 摇杆 X，右为正
    ///   - y: 摇杆 Y，上为正
    ///   - count: 菜单项数
    ///   - threshold: 选中阈值，需高于死区
    public static func sector(x: Double, y: Double, count: Int, threshold: Double) -> Int? {
        guard count > 0 else { return nil }
        let magnitude = (x * x + y * y).squareRoot()
        guard magnitude >= threshold else { return nil }

        // atan2(x, y)：正上方为 0°，顺时针递增
        var degrees = atan2(x, y) * 180 / .pi
        if degrees < 0 { degrees += 360 }

        let step = 360.0 / Double(count)
        let index = Int((degrees / step).rounded()) % count
        return index
    }

    /// 第 i 项在圆周上的中心角（度，正上方为 0，顺时针）。渲染用。
    public static func angle(forItem i: Int, count: Int) -> Double {
        guard count > 0 else { return 0 }
        return Double(i) * (360.0 / Double(count))
    }
}
