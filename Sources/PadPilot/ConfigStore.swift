import Foundation
import PadPilotCore

/// 配置的加载、监听、热重载。
/// 【原则】校验失败时保留上一份可用配置并报错，绝不让 app 变砖。
final class ConfigStore {

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/padpilot")
    static let file = directory.appendingPathComponent("config.yaml")

    private(set) var config: Config
    /// 启动时配置就没解析成功的话，错误留在这里，交给上层显示出来
    private(set) var startupError: String?
    /// (新配置, 错误信息) —— 二者只会有一个非 nil
    var onChange: ((Config?, String?) -> Void)?

    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var directoryFD: CInt = -1
    private var fileFD: CInt = -1
    private var debounce: DispatchWorkItem?

    init() {
        try? FileManager.default.createDirectory(
            at: Self.directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: Self.file.path) {
            try? DefaultConfig.yaml.write(to: Self.file, atomically: true, encoding: .utf8)
        }
        // 首次加载失败也要能起来，用内置默认值兜底。
        // 但【必须吵】—— 悄悄退回默认值的话，用户看到的是「我的窗口目标怎么都没了、
        // 只剩下应用级的」，完全猜不到是配置没解析成功。这个坑真踩过。
        do {
            config = try ConfigLoader.load(path: Self.file)
        } catch {
            startupError = "\(error)"
            config = (try? ConfigLoader.load(yaml: DefaultConfig.yaml)) ?? Config()
        }
    }

    /// 监听要盯【文件】和【目录】两个对象：
    ///   - 文件：`>>` 追加、vim 就地写 这类改动
    ///   - 目录：编辑器常用的「写临时文件 + rename」原子保存（此时原 fd 已失效）
    /// 只盯其中一个都会漏掉另一半。
    func startWatching() {
        watchDirectory()
        watchFile()
    }

    private func watchDirectory() {
        directorySource?.cancel()
        directoryFD = open(Self.directory.path, O_EVTONLY)
        guard directoryFD >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: directoryFD, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            // 原子保存会换掉 inode，旧的文件 fd 已经指向不存在的东西了，得重新挂
            self?.watchFile()
            self?.scheduleReload()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.directoryFD, fd >= 0 { close(fd); self?.directoryFD = -1 }
        }
        source.resume()
        directorySource = source
    }

    private func watchFile() {
        fileSource?.cancel()
        fileFD = open(Self.file.path, O_EVTONLY)
        guard fileFD >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileFD,
            eventMask: [.write, .extend, .rename, .delete, .attrib], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = self.fileSource?.data ?? []
            if flags.contains(.rename) || flags.contains(.delete) {
                self.watchFile()          // 文件被换掉了，重新挂
            }
            self.scheduleReload()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.fileFD, fd >= 0 { close(fd); self?.fileFD = -1 }
        }
        source.resume()
        fileSource = source
    }

    func reloadNow() {
        do {
            let newConfig = try ConfigLoader.load(path: Self.file)
            config = newConfig
            Log.write("配置解析成功")
            onChange?(newConfig, nil)
        } catch {
            // 保留旧配置，只报错
            Log.write("配置解析失败，沿用旧配置: \(error)")
            onChange?(nil, "\(error)")
        }
    }

    private func scheduleReload() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reloadNow() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

}
