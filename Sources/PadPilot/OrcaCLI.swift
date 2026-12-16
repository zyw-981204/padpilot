import Foundation
import Darwin
import PadPilotCore

/// Only called off the main thread. Orca owns session discovery and navigation.
enum OrcaCLI {
    static func inventory() throws -> OrcaSessionInventory {
        try OrcaSessionInventory.decode(run(["terminal", "list", "--limit", "1000", "--json"]))
    }

    static func switchTo(_ terminal: OrcaTerminal) throws {
        let data = try run(["terminal", "switch", "--terminal", terminal.handle, "--json"])
        try OrcaSwitchReceipt.verify(data, terminal: terminal)
    }

    static func create(in workspace: OrcaWorkspaceTarget, kind: OrcaCreationKind) throws -> OrcaTerminal {
        guard workspace.canCreate else { throw OrcaCreationError.unsupportedWorkspace }
        // Explicit identity avoids Orca's active-workspace/cwd inference. No shell interpolation.
        let selector = "id:" + workspace.worktreeId
        let arguments = kind == .terminal
            ? ["terminal", "create", "--worktree", selector, "--json"]
            : ["agent", "launch", "--agent", kind.rawValue, "--surface", "terminal", "--worktree", selector, "--json"]
        do {
            let receipt = try OrcaCreationReceipt.decode(run(arguments), kind: kind, workspace: workspace)
            return try receipt.resolve(in: inventory(), workspace: workspace)
        } catch {
            // Once submitted, even a timeout/nonzero exit can hide an accepted mutation.
            throw OrcaCreationError.unconfirmed
        }
    }

    static func create(in workspace: OrcaWorkspaceTarget, shortcut: OrcaQuickCommand) throws -> OrcaTerminal {
        guard workspace.canCreate, shortcut.isApplicable(to: workspace) else { throw OrcaCreationError.unsupportedWorkspace }
        do {
            let data = try run(shortcut.arguments(in: workspace))
            let receipt = try OrcaCreationReceipt.decode(data, kind: shortcut.action == "agent-prompt" ? .codex : .terminal, workspace: workspace)
            return try receipt.resolve(in: inventory(), workspace: workspace)
        } catch { throw OrcaCreationError.unconfirmed }
    }

    private static func executable() throws -> URL {
        let candidates = [
            "/Applications/Orca.app/Contents/Resources/bin/orca",
            NSHomeDirectory() + "/Applications/Orca.app/Contents/Resources/bin/orca",
            "/opt/homebrew/bin/orca", "/usr/local/bin/orca"
        ]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw OrcaSessionError.unavailable
        }
        return URL(fileURLWithPath: path)
    }

    private static func run(_ arguments: [String]) throws -> Data {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("padpilot-orca-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("output.json")
        let errorURL = directory.appendingPathComponent("error.txt")
        for url in [outputURL, errorURL] {
            guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                                  attributes: [.posixPermissions: 0o600]) else {
                throw OrcaSessionError.unavailable
            }
        }
        let output = try FileHandle(forWritingTo: outputURL)
        let errors = try FileHandle(forWritingTo: errorURL)
        defer { try? output.close(); try? errors.close() }
        let process = Process()
        process.executableURL = try executable()
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ORCA_") }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "")
        environment["ORCA_BACKGROUND_LAUNCH"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { throw OrcaSessionError.unavailable }
        if finished.wait(timeout: .now() + 10) == .timedOut {
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + 1) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 1)
            }
            throw OrcaSessionError.timedOut
        }
        guard process.terminationStatus == 0 else { throw OrcaSessionError.unavailable }
        let size = try FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int ?? 0
        guard size <= 8_000_000 else { throw OrcaSessionError.invalidResponse }
        return try Data(contentsOf: outputURL)
    }
}
