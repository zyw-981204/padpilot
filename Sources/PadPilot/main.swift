import AppKit
import PadPilotCore

// `--check-config` 只解析配置然后退出，不起 GUI、不碰任何系统权限。
// harness 的验证脚本靠它确认配置是好的，否则唯一的办法是起 app 再翻日志。
if CommandLine.arguments.contains("--check-config") {
    do {
        let config = try ConfigLoader.load(path: ConfigStore.file)
        let windows = config.menus["windows"]?.count ?? 0
        print("ok: \(config.bindings.count) 个按键绑定，\(config.menus.count) 个菜单，"
              + "队列 \(windows)/\(Config.maxMenuItems) 项，toastMs=\(config.osd.toastMs)")
        exit(0)
    } catch {
        FileHandle.standardError.write("配置有误: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// LSUIElement：不进 Dock、永不成为前台 app。
// 手柄输入靠 GCController.shouldMonitorBackgroundEvents 拿到，不需要抢前台。
app.setActivationPolicy(.accessory)
app.run()
