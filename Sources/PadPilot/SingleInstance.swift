import AppKit

/// 单实例保护。
///
/// 【为什么必须有】两个实例同时跑时每个手柄事件被处理两次：
/// 语音键的 Fn 发两下 → 输入法开了又立刻关（识别/待识别反复横跳）；
/// 方向键走两格；两边配置还可能不同步，症状极其费解。
///
/// 【为什么不能只按 bundle id 找】用 `swift run` 或直接跑 `.build/.../PadPilot`
/// 启动的裸二进制**没有 bundle identifier**，`NSRunningApplication` 根本看不见它。
/// 实测被这种僵尸坑过一次。所以用文件锁兜底 —— 不管以什么形式启动都拦得住。
enum SingleInstance {

    private static var lockFD: CInt = -1
    private static let lockPath = NSHomeDirectory() + "/Library/Caches/dev.evan.padpilot.lock"

    /// 返回 false 表示已经有别的实例在跑，本进程应当退出。
    static func acquire(bundleId: String) -> Bool {
        // ① 文件锁：对裸二进制也有效
        lockFD = open(lockPath, O_CREAT | O_RDWR, 0o644)
        if lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
            Log.write("已有实例持有锁（\(lockPath)），本进程退出")
            bringExistingToFront(bundleId: bundleId)
            return false
        }
        // 记下自己的 pid，方便排查
        if lockFD >= 0 {
            ftruncate(lockFD, 0)
            let pid = "\(ProcessInfo.processInfo.processIdentifier)\n"
            _ = pid.withCString { write(lockFD, $0, strlen($0)) }
        }

        // ② bundle 检查作为补充：文件锁在极端情况下可能失效（比如锁文件被删）
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { $0.processIdentifier != me }
        if !others.isEmpty {
            Log.write("检测到已有实例 pid=\(others.map(\.processIdentifier))，本进程退出")
            others.first?.activate(options: [])
            return false
        }
        return true
    }

    private static func bringExistingToFront(bundleId: String) {
        let me = ProcessInfo.processInfo.processIdentifier
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .first { $0.processIdentifier != me }?
            .activate(options: [])
    }
}
