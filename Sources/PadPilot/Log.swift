import Foundation

/// 极简日志，写到 ~/Library/Logs/PadPilot.log。
/// 测试期最有用的东西：出问题时能直接看到"读到了什么、做了什么、为什么失败"。
enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/PadPilot.log")
    private static let queue = DispatchQueue(label: "padpilot.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static let pid = ProcessInfo.processInfo.processIdentifier

    static func write(_ message: String) {
        // 带上 pid：一旦有两个实例同时写这个文件，一眼就能看出来
        let line = "[\(formatter.string(from: Date())) #\(pid)] \(message)\n"
        queue.async {
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    /// 只在文件过大时才截断。
    /// 原来每次启动都清空，结果排查问题时一重启就把现场证据冲没了 —— 踩过一次。
    static func startSession() {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if (size ?? 0) > 2_000_000 {
            try? "".write(to: url, atomically: true, encoding: .utf8)
        }
        write("=== PadPilot 启动 pid=\(pid) ===")
    }

    static var path: String { url.path }
}
