import AppKit
import PadPilotCore

/// 录制键盘按键。
///
/// 两条捕获路径：
///   - `keyDown`：普通键（含修饰键组合），例如 ⌘⇧P
///   - `flagsChanged`：**单独按下再松开一个修饰键**，例如 Fn、Control
///     Fn 在 macOS 上不产生 keyDown，只走 flagsChanged，不监听它就永远录不到。
///
/// local monitor 返回 nil 把事件吞掉 —— 否则录制时按的键会真的打进面板里。
final class KeyCapture {

    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    /// 单独按下的修饰键；若在松开前来了 keyDown，说明是组合键，作废
    private var pendingModifier: (name: String, keyCode: UInt16)?

    var onCaptured: ((Hotkey) -> Void)?
    var onFailed: ((String) -> Void)?

    var isCapturing: Bool { keyMonitor != nil }

    func start() {
        stop()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            self?.handleKeyDown(event)
            return nil
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            self?.handleFlagsChanged(event)
            return nil
        }
    }

    func stop() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        keyMonitor = nil
        flagsMonitor = nil
        pendingModifier = nil
    }

    // MARK: - 普通键

    private func handleKeyDown(_ event: NSEvent) {
        pendingModifier = nil   // 有正经按键了，不是"单独按修饰键"

        let keyCode = UInt16(event.keyCode)
        guard let name = Keycodes.table.first(where: { $0.value == keyCode && $0.key != "globe" && $0.key != "function" })?.key else {
            onFailed?("不支持的按键（keyCode \(keyCode)）。字母数字、方向键、F1–F20、回车、Esc、空格都可以。")
            return
        }
        var mods: ModifierSet = []
        var parts: [String] = []
        // 注意：不从 keyDown 里取 .function —— 方向键等自带这个标志，
        // 取了会把「↑」误录成「fn+↑」。Fn 只从 flagsChanged 路径录。
        if event.modifierFlags.contains(.control) { mods.insert(.control); parts.append("ctrl") }
        if event.modifierFlags.contains(.option)  { mods.insert(.option);  parts.append("opt") }
        if event.modifierFlags.contains(.shift)   { mods.insert(.shift);   parts.append("shift") }
        if event.modifierFlags.contains(.command) { mods.insert(.command); parts.append("cmd") }
        parts.append(name)

        onCaptured?(Hotkey(keyCode: keyCode, modifiers: mods, source: parts.joined(separator: "+")))
    }

    // MARK: - 单独的修饰键（Fn 走这条）

    private func handleFlagsChanged(_ event: NSEvent) {
        let keyCode = UInt16(event.keyCode)
        guard let name = Self.modifierName(forKeyCode: keyCode) else { return }
        let isDown = Self.isModifierDown(name: name, flags: event.modifierFlags)

        if isDown {
            pendingModifier = (name, keyCode)
        } else if let pending = pendingModifier, pending.keyCode == keyCode {
            // 单独按下又松开，中间没有别的键 → 录成这个修饰键本身
            pendingModifier = nil
            onCaptured?(Hotkey(keyCode: keyCode, modifiers: [], source: name))
        }
    }

    private static func modifierName(forKeyCode code: UInt16) -> String? {
        switch code {
        case 0x3B, 0x3E: return "ctrl"
        case 0x3A, 0x3D: return "opt"
        case 0x38, 0x3C: return "shift"
        case 0x37, 0x36: return "cmd"
        case 0x3F:       return "fn"
        default:         return nil
        }
    }

    private static func isModifierDown(name: String, flags: NSEvent.ModifierFlags) -> Bool {
        switch name {
        case "ctrl":  return flags.contains(.control)
        case "opt":   return flags.contains(.option)
        case "shift": return flags.contains(.shift)
        case "cmd":   return flags.contains(.command)
        case "fn":    return flags.contains(.function)
        default:      return false
        }
    }
}
