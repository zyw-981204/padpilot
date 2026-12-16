import Foundation
import GameController
import CoreHaptics

/// 手柄震动。躺着看远处大屏时的无视觉反馈通道。
/// 【降级原则】Xbox 手柄在 macOS 上的 haptics 支持不确定，
/// 这里全程 try? / 判空，失败一律静默，绝不影响主链路。
final class Haptics {

    private var engine: CHHapticEngine?
    private(set) var isAvailable = false

    func attach(to controller: GCController) {
        guard let haptics = controller.haptics,
              let engine = haptics.createEngine(withLocality: .default) else {
            isAvailable = false
            return
        }
        engine.isAutoShutdownEnabled = true
        do {
            try engine.start()
            self.engine = engine
            isAvailable = true
        } catch {
            isAvailable = false
        }
    }

    func detach() {
        engine?.stop()
        engine = nil
        isAvailable = false
    }

    /// 成功：短促一下
    func success() { pulse(times: 1, intensity: 0.7, duration: 0.06) }
    /// 降级（只激活了 app，没命中具体窗口）：两下
    func degraded() { pulse(times: 2, intensity: 0.6, duration: 0.05) }
    /// 失败：一记长的
    func failure() { pulse(times: 1, intensity: 1.0, duration: 0.28) }
    /// agent 跑完了叫你：三短震，跟切窗口的单震明显区分开
    func notify() { pulse(times: 3, intensity: 0.9, duration: 0.07) }

    private func pulse(times: Int, intensity: Float, duration: TimeInterval) {
        guard let engine, isAvailable else { return }
        var events: [CHHapticEvent] = []
        for i in 0..<times {
            events.append(CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    .init(parameterID: .hapticIntensity, value: intensity),
                    .init(parameterID: .hapticSharpness, value: 0.5),
                ],
                relativeTime: Double(i) * (duration + 0.07),
                duration: duration))
        }
        guard let pattern = try? CHHapticPattern(events: events, parameters: []),
              let player = try? engine.makePlayer(with: pattern) else { return }
        try? player.start(atTime: CHHapticTimeImmediate)
    }
}
