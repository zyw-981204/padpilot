import Foundation

/// 把绑定写回 YAML 配置文件。
///
/// 【为什么不整体重新序列化】那样会把用户写的注释全部冲掉。
/// 这里只做外科手术：定位到目标按键的那几行，换掉，其余一个字节不动。
public enum BindingWriter {

    public enum Gesture: String, CaseIterable, Sendable {
        case tap, hold, doubleTap

        public var label: String {
            switch self {
            case .tap: return "短按"
            case .hold: return "长按"
            case .doubleTap: return "双击"
            }
        }
    }

    /// 把 Action 渲染成 YAML 行内 map
    public static func render(_ action: Action) -> String {
        switch action {
        case .hotkey(let hk):
            return "{ action: hotkey, keys: \"\(hk.source)\" }"
        case .doubleTapModifier(let m):
            return "{ action: doubleTapModifier, modifier: \"\(m.name)\" }"
        case .activateWindow(let t):
            var s = "{ action: activateWindow, app: \"\(t.app)\", label: \"\(escape(t.label))\""
            if let p = t.titlePattern { s += ", title: \"\(escape(p))\"" }
            if let p = t.tabPattern { s += ", tab: \"\(escape(p))\"" }
            return s + " }"
        case .cycleWindow(let dir):
            return "{ action: cycleWindow, dir: \(dir.rawValue) }"
        case .backToPrevious:
            return "{ action: backToPrevious }"
        case .gotoNotification:
            return "{ action: gotoNotification }"
        case .mouseClick(let right):
            return "{ action: mouseClick, right: \(right) }"
        case .moveMouse:
            return "{ action: mouseClick, right: false }"   // 由右摇杆产生，配置里写不出来
        case .openRadial(let menu):
            return "{ action: radial, menu: \(menu) }"
        case .pushFrontWindow:
            return "{ action: pushWindow }"
        case .bindFrontWindow(let slot):
            return "{ action: bindWindow, slot: \(slot) }"
        case .shell(let cmd):
            return "{ action: shell, command: \"\(escape(cmd))\" }"
        case .showPanel:
            return "{ action: showPanel }"
        case .showSessionPicker:
            return "{ action: quickSelect }"
        case .toggleHUD:
            return "{ action: toggleHud }"
        case .holdKey(let hk):
            return "{ action: holdKey, keys: \"\(hk.source)\" }"
        case .keyDownOnly(let hk), .keyUpOnly(let hk):
            return "{ action: holdKey, keys: \"\(hk.source)\" }"
        case .scroll:
            return "{ action: shell, command: \"true\" }"   // scroll 不该被绑定，兜底
        }
    }

    /// 渲染一个按键的完整条目（含缩进）
    public static func renderEntry(button: PadButton, binding: Binding) -> [String] {
        // 只有一个 tap 时用简写，配置文件更耐看
        if let tap = binding.tap, binding.hold == nil, binding.doubleTap == nil {
            return ["  \(button.rawValue): \(render(tap))"]
        }
        var lines = ["  \(button.rawValue):"]
        if let a = binding.tap       { lines.append("    tap: \(render(a))") }
        if let a = binding.hold      { lines.append("    hold: \(render(a))") }
        if let a = binding.doubleTap { lines.append("    doubleTap: \(render(a))") }
        return lines
    }

    /// 把某个按键的绑定写进 YAML 文本，返回新文本。
    /// 已存在则原地替换，不存在则追加到 bindings 段末尾。binding 为空则删除该条目。
    public static func setBinding(in yaml: String,
                                  button: PadButton,
                                  binding: Binding) throws -> String {
        var lines = yaml.components(separatedBy: "\n")

        guard let bindingsIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "bindings:"
        }) else {
            throw ConfigError("配置里找不到 bindings: 段")
        }

        // bindings 段的范围：直到下一个顶格的 key
        var blockEnd = lines.count
        for i in (bindingsIndex + 1)..<lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !line.hasPrefix(" ") { blockEnd = i; break }
        }

        // 在段内定位这个按键（接受配置里用过的别名写法）
        let names = aliases(of: button)
        var entryStart: Int?
        for i in (bindingsIndex + 1)..<blockEnd {
            let line = lines[i]
            guard line.hasPrefix("  "), !line.hasPrefix("   ") else { continue }
            let key = line.dropFirst(2).prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
            if names.contains(key.lowercased()) { entryStart = i; break }
        }

        let newLines = binding.isEmpty ? [] : renderEntry(button: button, binding: binding)

        if let start = entryStart {
            // 条目的范围：从 key 行开始，到下一个同级 key（或段末）
            var end = blockEnd
            for i in (start + 1)..<blockEnd {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                // 注释行归属下一个条目，不吞进来
                if trimmed.hasPrefix("#") { end = i; break }
                if line.hasPrefix("  "), !line.hasPrefix("   ") { end = i; break }
                if !line.hasPrefix(" ") { end = i; break }
            }
            lines.replaceSubrange(start..<end, with: newLines)
        } else if !newLines.isEmpty {
            // 追加到段末（跳过末尾空行，别插在空行后面）
            var insertAt = blockEnd
            while insertAt > bindingsIndex + 1,
                  lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                insertAt -= 1
            }
            lines.insert(contentsOf: newLines, at: insertAt)
        }

        return lines.joined(separator: "\n")
    }

    private static func aliases(of button: PadButton) -> Set<String> {
        var names: Set<String> = [button.rawValue.lowercased()]
        switch button {
        case .l1: names.formUnion(["lb", "leftshoulder"])
        case .r1: names.formUnion(["rb", "rightshoulder"])
        case .l2: names.formUnion(["lt", "lefttrigger"])
        case .r2: names.formUnion(["rt", "righttrigger"])
        case .l3: names.formUnion(["leftstickbutton", "leftthumbstick"])
        case .r3: names.formUnion(["rightstickbutton", "rightthumbstick"])
        case .dpadUp: names.insert("up")
        case .dpadDown: names.insert("down")
        case .dpadLeft: names.insert("left")
        case .dpadRight: names.insert("right")
        case .menu: names.insert("start")
        case .options: names.formUnion(["select", "back"])
        default: break
        }
        return names
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
