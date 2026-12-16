import Foundation
import PadPilotCore

/// 一条来自外部工具（Claude Code 的 hook 等）的通知。
struct AgentNotification: Equatable, Identifiable {
    let id: String
    let message: String
    let app: String
    let tab: String?
    let cwd: String?
    let receivedAt: Date

    var target: WindowTarget {
        WindowTarget(label: tab.map { TitleNormalizer.strip($0) } ?? message,
                     app: app, titlePattern: nil,
                     tabPattern: tab.map { NSRegularExpression.escapedPattern(for: TitleNormalizer.strip($0)) })
    }
}

/// 监听 inbox 目录。
///
/// 【为什么用文件而不是端口】不用申请网络权限、不用管端口占用，
/// hook 里一行 `echo > file` 就能接，任何语言任何工具都能用。
/// 而且配置热重载已经有 FSEvents 的基础设施，复用即可。
final class NotificationInbox {

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/state/padpilot/inbox")

    var onReceived: ((AgentNotification) -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var fd: CInt = -1
    private var debounce: DispatchWorkItem?

    func start() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        // 启动时先把积压的收掉（可能是 PadPilot 没开时 agent 跑完的）
        drain()

        fd = open(Self.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.scheduleDrain() }
        src.setCancelHandler { [weak self] in
            if let fd = self?.fd, fd >= 0 { close(fd) }
        }
        src.resume()
        source = src
    }

    private func scheduleDrain() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.drain() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// 读走所有信号文件并删除 —— 处理过就不该再触发
    private func drain() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where file.pathExtension == "json" {
            defer { try? FileManager.default.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file),
                  let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                Log.write("通知文件解析失败: \(file.lastPathComponent)")
                continue
            }
            let notification = AgentNotification(
                id: file.lastPathComponent,
                message: raw["message"] as? String ?? "任务完成",
                app: raw["app"] as? String ?? "com.mitchellh.ghostty",
                tab: raw["tab"] as? String,
                cwd: raw["cwd"] as? String,
                receivedAt: Date())
            Log.write("收到通知: \(notification.message) tab=\(notification.tab ?? "-")")
            onReceived?(notification)
        }
    }
}
