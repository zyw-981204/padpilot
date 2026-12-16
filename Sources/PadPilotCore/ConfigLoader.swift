import Foundation
import Yams

public enum ConfigLoader {

    public static func load(yaml text: String) throws -> Config {
        guard let root = try Yams.load(yaml: text) as? [String: Any] else {
            throw ConfigError("配置根节点必须是一个 map")
        }
        var config = Config()
        if let input = root["input"] as? [String: Any] {
            config.input = try parseInput(input)
        }
        if let osd = root["osd"] as? [String: Any] {
            if let v = try integer(osd["toastMs"], "osd.toastMs") { config.osd.toastMs = v }
            guard OSDConfig.toastMsRange.contains(Double(config.osd.toastMs)) else {
                throw ConfigError("osd.toastMs 必须在 \(OSDConfig.toastMsRange) 之间，当前 \(config.osd.toastMs)")
            }
        }
        if let hud = root["hud"] as? [String: Any] {
            if let v = hud["enabled"] as? Bool { config.hud.enabled = v }
            if let raw = hud["corner"] {
                guard let name = raw as? String, let corner = HUDCorner(rawValue: name) else {
                    throw ConfigError("hud.corner 只能是 \(HUDCorner.allCases.map(\.rawValue).joined(separator: " / "))，当前是 \(raw)")
                }
                config.hud.corner = corner
            }
            if let v = try integer(hud["refreshMs"], "hud.refreshMs") { config.hud.refreshMs = v }
            guard HUDConfig.refreshMsRange.contains(Double(config.hud.refreshMs)) else {
                throw ConfigError("hud.refreshMs 必须在 \(HUDConfig.refreshMsRange) 之间，当前 \(config.hud.refreshMs)")
            }
        }
        if let bindings = root["bindings"] as? [String: Any] {
            config.bindings = try parseBindings(bindings)
        }
        if let menus = root["menus"] as? [String: Any] {
            for name in Config.builtinMenus where menus[name] != nil {
                throw ConfigError("menus.\(name) 是内置菜单，槽位数量跟着 windows 列表自动生成（共 \(Config.maxMenuItems) 格），请把配置里的这一段删掉")
            }
            config.menus = try parseMenus(menus)
        }
        // 内置菜单在校验之前注入，这样 radial 引用它才找得到
        config.menus["bind"] = Config.bindMenu(windows: config.menus["windows"] ?? [])
        try validate(config)
        return config
    }

    public static func load(path: URL) throws -> Config {
        let text = try String(contentsOf: path, encoding: .utf8)
        return try load(yaml: text)
    }

    // MARK: - input

    private static func parseInput(_ d: [String: Any]) throws -> InputConfig {
        var c = InputConfig()
        if let v = try number(d["deadzone"], "input.deadzone") { c.deadzone = v }
        if let v = try number(d["selectThreshold"], "input.selectThreshold") { c.selectThreshold = v }
        if let v = try integer(d["holdMs"], "input.holdMs") { c.holdMs = v }
        if let v = try integer(d["doubleTapMs"], "input.doubleTapMs") { c.doubleTapMs = v }
        if let v = try integer(d["selectDwellMs"], "input.selectDwellMs") { c.selectDwellMs = v }
        if let v = try number(d["mouseSpeed"], "input.mouseSpeed") { c.mouseSpeed = v }
        if let v = try number(d["mouseCurve"], "input.mouseCurve") { c.mouseCurve = v }
        if let v = try number(d["scrollSpeed"], "input.scrollSpeed") { c.scrollSpeed = v }
        if let raw = d["mouseStick"] {
            guard let name = raw as? String, let stick = Stick(rawValue: name.lowercased()) else {
                throw ConfigError("input.mouseStick 只能是 left 或 right，当前是 \(raw)")
            }
            c.mouseStick = stick
        }

        guard (0...0.9).contains(c.deadzone) else {
            throw ConfigError("input.deadzone 必须在 0…0.9 之间，当前 \(c.deadzone)")
        }
        guard c.selectThreshold > c.deadzone else {
            throw ConfigError("input.selectThreshold(\(c.selectThreshold)) 必须大于 deadzone(\(c.deadzone))，否则摇杆一动就会误选")
        }
        guard c.holdMs > 0, c.doubleTapMs > 0 else {
            throw ConfigError("holdMs / doubleTapMs 必须为正数")
        }
        guard InputConfig.selectDwellMsRange.contains(Double(c.selectDwellMs)) else {
            throw ConfigError("input.selectDwellMs 必须在 \(InputConfig.selectDwellMsRange) 之间，当前 \(c.selectDwellMs)")
        }
        guard InputConfig.mouseSpeedRange.contains(c.mouseSpeed) else {
            throw ConfigError("input.mouseSpeed 必须在 \(InputConfig.mouseSpeedRange) 之间，当前 \(c.mouseSpeed)")
        }
        guard InputConfig.mouseCurveRange.contains(c.mouseCurve) else {
            throw ConfigError("input.mouseCurve 必须在 \(InputConfig.mouseCurveRange) 之间，当前 \(c.mouseCurve)")
        }
        guard InputConfig.scrollSpeedRange.contains(c.scrollSpeed) else {
            throw ConfigError("input.scrollSpeed 必须在 \(InputConfig.scrollSpeedRange) 之间，当前 \(c.scrollSpeed)")
        }
        return c
    }

    /// YAML 里 1500 是 Int、1500.0 是 Double，两种都要认。
    /// 【关键】写了、但不是数字，必须报错 —— 静默跳过会让用户以为设置生效了，
    /// 实际上悄悄退回了默认值，表现就是「刚调完就被还原」。
    private static func number(_ any: Any?, _ context: String) throws -> Double? {
        guard let any else { return nil }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        throw ConfigError("\(context) 必须是数字，当前是 \(any)")
    }

    /// 整数型设置。面板滑块给出的是 Double（2508.06 这种），
    /// 这里四舍五入收下，而不是当它不存在。
    private static func integer(_ any: Any?, _ context: String) throws -> Int? {
        try number(any, context).map { Int($0.rounded()) }
    }

    // MARK: - bindings

    private static func parseBindings(_ d: [String: Any]) throws -> [PadButton: Binding] {
        var out: [PadButton: Binding] = [:]
        for (rawKey, value) in d {
            guard let button = matchButton(rawKey) else {
                throw ConfigError("不认识的按键名 \"\(rawKey)\"。可用: \(PadButton.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            guard let spec = value as? [String: Any] else {
                throw ConfigError("bindings.\(rawKey) 必须是一个 map")
            }
            var binding = Binding()
            // 简写形式：直接写 action，等价于只绑 tap
            if spec["action"] != nil {
                binding.tap = try parseAction(spec, context: "bindings.\(rawKey)")
            } else {
                if let t = spec["tap"] as? [String: Any] {
                    binding.tap = try parseAction(t, context: "bindings.\(rawKey).tap")
                }
                if let h = spec["hold"] as? [String: Any] {
                    binding.hold = try parseAction(h, context: "bindings.\(rawKey).hold")
                }
                if let dt = spec["doubleTap"] as? [String: Any] {
                    binding.doubleTap = try parseAction(dt, context: "bindings.\(rawKey).doubleTap")
                }
            }
            if binding.isEmpty {
                throw ConfigError("bindings.\(rawKey) 没有绑定任何手势（需要 action / tap / hold / doubleTap 之一）")
            }
            out[button] = binding
        }
        return out
    }

    /// 按键名大小写不敏感，并接受几种常见别名
    private static func matchButton(_ raw: String) -> PadButton? {
        let k = raw.lowercased()
        if let direct = PadButton.allCases.first(where: { $0.rawValue.lowercased() == k }) {
            return direct
        }
        switch k {
        case "lb", "leftshoulder": return .l1
        case "rb", "rightshoulder": return .r1
        case "lt", "lefttrigger": return .l2
        case "rt", "righttrigger": return .r2
        case "leftstickbutton", "leftthumbstick": return .l3
        case "rightstickbutton", "rightthumbstick": return .r3
        case "up": return .dpadUp
        case "down": return .dpadDown
        case "left": return .dpadLeft
        case "right": return .dpadRight
        case "start": return .menu
        case "select", "back": return .options
        default: return nil
        }
    }

    // MARK: - actions

    private static func parseAction(_ d: [String: Any], context: String) throws -> Action {
        guard let kind = d["action"] as? String else {
            throw ConfigError("\(context) 缺少 action 字段")
        }
        switch kind.lowercased() {
        case "hotkey":
            guard let keys = d["keys"] as? String else {
                throw ConfigError("\(context) 的 hotkey 缺少 keys 字段")
            }
            return .hotkey(try Keycodes.parse(keys))

        case "doubletapmodifier":
            let name = (d["modifier"] as? String) ?? "control"
            guard let m = Modifier.named(name) else {
                throw ConfigError("\(context) 不认识的修饰键 \"\(name)\"")
            }
            return .doubleTapModifier(m)

        case "activatewindow":
            return .activateWindow(try parseWindowTarget(d, context: context))

        case "cyclewindow":
            let dir = (d["dir"] as? String) ?? "next"
            guard let c = CycleDirection(rawValue: dir.lowercased()) else {
                throw ConfigError("\(context) 的 dir 只能是 next 或 prev，当前 \"\(dir)\"")
            }
            return .cycleWindow(c)

        case "mouseclick", "click":
            let right = (d["right"] as? Bool) ?? ((d["button"] as? String)?.lowercased() == "right")
            return .mouseClick(right: right)

        case "gotonotification", "goto":
            return .gotoNotification

        case "backtoprevious", "back":
            return .backToPrevious

        case "radial":
            guard let menu = d["menu"] as? String else {
                throw ConfigError("\(context) 的 radial 缺少 menu 字段")
            }
            return .openRadial(menu: menu)

        case "pushwindow", "push":
            return .pushFrontWindow

        case "bindwindow":
            guard let slot = d["slot"] as? Int else {
                throw ConfigError("\(context) 的 bindWindow 缺少 slot 字段")
            }
            return .bindFrontWindow(slot: slot)

        case "holdkey":
            guard let keys = d["keys"] as? String else {
                throw ConfigError("\(context) 的 holdKey 缺少 keys 字段")
            }
            return .holdKey(try Keycodes.parse(keys))

        case "showpanel":
            return .showPanel
        case "quickselect":
            return .showSessionPicker

        case "togglehud", "hud":
            return .toggleHUD

        case "shell":
            guard let cmd = d["command"] as? String else {
                throw ConfigError("\(context) 的 shell 缺少 command 字段")
            }
            return .shell(cmd)

        default:
            throw ConfigError("\(context) 不认识的 action 类型 \"\(kind)\"")
        }
    }

    private static func parseWindowTarget(_ d: [String: Any], context: String) throws -> WindowTarget {
        guard let app = d["app"] as? String else {
            throw ConfigError("\(context) 缺少 app（bundle identifier）")
        }
        let label = (d["label"] as? String) ?? app
        let title = d["title"] as? String
        let tab = d["tab"] as? String
        if let rawOrca = d["orca"] {
            guard app == OrcaSessionTarget.bundleId, title == nil, tab == nil,
                  let orca = rawOrca as? [String: Any],
                  let worktree = orca["worktree"] as? String,
                  let tabId = orca["tab"] as? String,
                  let pane = orca["pane"] as? String,
                  let host = orca["host"] as? String,
                  [worktree, tabId, pane, host].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw ConfigError("\(context) 的 Orca 会话信息不完整，或同时设置了窗口标题规则，请重新选择会话。")
            }
            return WindowTarget(label: label, app: app, titlePattern: nil,
                                orca: .init(worktreeId: worktree, tabId: tabId, leafId: pane, hostId: host))
        }
        if let t = title {
            // 提前校验正则，别等到运行时才炸
            _ = try? NSRegularExpression(pattern: t)
            if (try? NSRegularExpression(pattern: t)) == nil {
                throw ConfigError("\(context) 的 title 不是合法正则: \"\(t)\"")
            }
        }
        return WindowTarget(label: label, app: app, titlePattern: title, tabPattern: tab)
    }

    // MARK: - menus

    private static func parseMenus(_ d: [String: Any]) throws -> [String: [MenuItem]] {
        var out: [String: [MenuItem]] = [:]
        for (name, value) in d {
            guard let list = value as? [Any] else {
                throw ConfigError("menus.\(name) 必须是一个列表")
            }
            var items: [MenuItem] = []
            for (i, raw) in list.enumerated() {
                guard let item = raw as? [String: Any] else {
                    throw ConfigError("menus.\(name)[\(i)] 必须是一个 map")
                }
                let context = "menus.\(name)[\(i)]"
                let label = (item["label"] as? String)
                    ?? (item["app"] as? String)
                    ?? "项目 \(i + 1)"
                // 没写 action 但写了 app 的，默认就是「切到这个窗口」
                let action: Action
                if item["action"] != nil {
                    action = try parseAction(item, context: context)
                } else if item["app"] != nil {
                    action = .activateWindow(try parseWindowTarget(item, context: context))
                } else {
                    throw ConfigError("\(context) 既没有 action 也没有 app，不知道要干什么")
                }
                items.append(MenuItem(label: label, action: action))
            }
            out[name] = items
        }
        return out
    }

    // MARK: - 整体校验

    private static func validate(_ c: Config) throws {
        // 引用了不存在的菜单，是最容易犯且运行时静默失效的错，必须提前拦
        for (button, binding) in c.bindings {
            for (gesture, action) in [("tap", binding.tap), ("hold", binding.hold), ("doubleTap", binding.doubleTap)] {
                if case .openRadial(let menu)? = action,
                   c.menus[menu] == nil, !Config.builtinMenus.contains(menu) {
                    throw ConfigError("bindings.\(button.rawValue).\(gesture) 引用了不存在的菜单 \"\(menu)\"")
                }
            }
        }
        for (name, items) in c.menus where items.count > Config.maxMenuItems {
            throw ConfigError("menus.\(name) 有 \(items.count) 项，超过雷达菜单上限 \(Config.maxMenuItems)（摇杆只有八个方向）")
        }
        for (name, items) in c.menus where items.isEmpty && name != "windows" {
            throw ConfigError("menus.\(name) 是空的")
        }
    }
}
