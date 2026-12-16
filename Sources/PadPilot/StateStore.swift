import Foundation
import PadPilotCore

/// 位置记忆的持久化。重启之后「我上次在哪」不该丢。
/// 存在 state 目录而不是 config 目录 —— 它是运行时状态，不是用户配置，不该混进 YAML。
typealias PositionState = SessionPosition

enum StateStore {
    private static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/state/padpilot")
    private static let file = directory.appendingPathComponent("position.json")

    static func load() -> PositionState {
        guard let data = try? Data(contentsOf: file),
              let state = try? JSONDecoder().decode(PositionState.self, from: data) else {
            return PositionState()
        }
        return state
    }

    static func save(_ state: PositionState) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: file, options: .atomic)
    }

    static func loadHistory() -> SessionHistory {
        let file = directory.appendingPathComponent("recent-sessions.json")
        guard let data = try? Data(contentsOf: file),
              let history = try? JSONDecoder().decode(SessionHistory.self, from: data) else { return .init() }
        return history
    }

    static func saveHistory(_ history: SessionHistory) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: directory.appendingPathComponent("recent-sessions.json"), options: .atomic)
    }
}
