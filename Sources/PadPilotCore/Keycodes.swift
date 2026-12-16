import Foundation

/// 键名 → macOS 虚拟键码。只收常用键，够绑快捷键用。
public enum Keycodes {
    public static let table: [String: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05,
        "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C,
        "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11,
        "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17,
        "9": 0x19, "7": 0x1A, "8": 0x1C, "0": 0x1D,
        "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26,
        "k": 0x28, "n": 0x2D, "m": 0x2E,
        "equal": 0x18, "minus": 0x1B, "rightbracket": 0x1E, "leftbracket": 0x21,
        "quote": 0x27, "semicolon": 0x29, "backslash": 0x2A, "comma": 0x2B,
        "slash": 0x2C, "period": 0x2F, "grave": 0x32,

        "return": 0x24, "enter": 0x24, "tab": 0x30, "space": 0x31,
        "delete": 0x33, "backspace": 0x33, "escape": 0x35, "esc": 0x35,
        "forwarddelete": 0x75,

        "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79,

        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60,
        "f6": 0x61, "f7": 0x62, "f8": 0x64, "f9": 0x65, "f10": 0x6D,
        "f11": 0x67, "f12": 0x6F, "f13": 0x69, "f14": 0x6B, "f15": 0x71,
        "f16": 0x6A, "f17": 0x40, "f18": 0x4F, "f19": 0x50, "f20": 0x5A,

        "keypadenter": 0x4C,
        // 修饰键本身也能当主键绑定（用于「双击 Control」「按住 Fn 说话」这类）
        "fn": 0x3F, "globe": 0x3F, "function": 0x3F,
        "ctrl": 0x3B, "opt": 0x3A, "shift": 0x38, "cmd": 0x37,
    ]

    /// 解析 "cmd+shift+return" 这种写法。
    public static func parse(_ spec: String) throws -> Hotkey {
        let parts = spec.lowercased()
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let keyName = parts.last else {
            throw ConfigError("快捷键为空: \"\(spec)\"")
        }
        var mods: ModifierSet = []
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command", "⌘": mods.insert(.command)
            case "shift", "⇧":          mods.insert(.shift)
            case "opt", "option", "alt", "⌥": mods.insert(.option)
            case "ctrl", "control", "⌃":      mods.insert(.control)
            case "fn", "globe", "function":   mods.insert(.function)
            default:
                throw ConfigError("不认识的修饰键 \"\(m)\"（出现在 \"\(spec)\"）")
            }
        }
        guard let code = table[keyName] else {
            throw ConfigError("不认识的按键 \"\(keyName)\"（出现在 \"\(spec)\"）。支持的键见 Keycodes.table")
        }
        return Hotkey(keyCode: code, modifiers: mods, source: spec)
    }

    /// 给 OSD 用的人类可读写法
    public static func describe(_ h: Hotkey) -> String {
        var s = ""
        if h.modifiers.contains(.function) { s += "fn " }
        if h.modifiers.contains(.control) { s += "⌃" }
        if h.modifiers.contains(.option)  { s += "⌥" }
        if h.modifiers.contains(.shift)   { s += "⇧" }
        if h.modifiers.contains(.command) { s += "⌘" }
        let name = table.first { $0.value == h.keyCode }?.key ?? "?"
        return s + name.uppercased()
    }
}
