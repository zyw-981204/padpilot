import Foundation

/// 手柄上的一个物理按键。名字同时是配置文件里的 key。
public enum PadButton: String, CaseIterable, Sendable {
    case a, b, x, y
    case l1, r1, l2, r2
    case l3, r3                        // 摇杆按下
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case menu, options                 // start / select
}

public enum Stick: String, Sendable {
    case left, right
}

/// InputSource 归一化后的语义事件。
/// 死区、去抖、长短按判定都已在 InputSource 里做完，Router 只处理语义。
public enum PadEvent: Equatable, Sendable {
    /// 短按：松开时按压时长 < holdMs。
    /// 若该键绑了 doubleTap，会推迟 doubleTapMs 才发出；没绑则零延迟。
    case tap(PadButton)
    /// 双击。只有该键真的绑了 doubleTap 时 InputSource 才会做这个判定。
    case doubleTapDetected(PadButton)
    /// 按住超过 holdMs 的瞬间（探针实测：按住期间手柄零重复事件，只能靠定时器）
    case holdBegan(PadButton)
    /// 长按后松开
    case holdEnded(PadButton)
    /// 摇杆越过死区后的归一化向量（y 向上为正）
    case stickMoved(Stick, x: Double, y: Double)
    /// 摇杆回到死区内
    case stickCentered(Stick)
}

/// 八方向。雷达菜单的格子按这个索引排列，正上方为 0，顺时针。
public enum Direction8: Int, CaseIterable, Sendable {
    case up = 0, upRight, right, downRight, down, downLeft, left, upLeft

    /// 由摇杆向量求方向。长度未达 threshold 时返回 nil（= 未选中）。
    public static func from(x: Double, y: Double, threshold: Double) -> Direction8? {
        let magnitude = (x * x + y * y).squareRoot()
        guard magnitude >= threshold else { return nil }
        // atan2(x, y)：正上方为 0，顺时针递增，正好对上 Direction8 的排列
        var degrees = atan2(x, y) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        let index = Int((degrees / 45).rounded()) % 8
        return Direction8(rawValue: index)
    }

    public var label: String {
        switch self {
        case .up: return "上"
        case .upRight: return "右上"
        case .right: return "右"
        case .downRight: return "右下"
        case .down: return "下"
        case .downLeft: return "左下"
        case .left: return "左"
        case .upLeft: return "左上"
        }
    }
}
