import XCTest
@testable import PadPilotCore

final class OrcaCreationTests: XCTestCase {
    private let workspace = OrcaWorkspaceTarget(hostId: "local", worktreeId: "repo::/path", name: "Workspace", groupName: "Project")
    private func data(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
    private func shortcut(_ fields: [String: Any]) throws -> OrcaQuickCommand {
        try JSONDecoder().decode(OrcaQuickCommand.self, from: data(fields))
    }
    func testCreateReceiptMustMatchWorkspaceHostAndTerminalSurface() throws {
        let good = ["ok": true, "result": ["terminal": ["handle": "new", "worktreeId": workspace.worktreeId, "executionHostId": "local"]]] as [String: Any]
        let receipt = try OrcaCreationReceipt.decode(data(good), kind: .terminal, workspace: workspace)
        XCTAssertEqual(receipt.handle, "new")
        for target in ["other", ""] {
            let bad: [String: Any] = ["ok": true, "result": ["terminal": ["handle": "new", "worktreeId": target]]]
            XCTAssertThrowsError(try OrcaCreationReceipt.decode(data(bad), kind: .terminal, workspace: workspace))
        }
        let remote: [String: Any] = ["ok": true, "result": ["terminal": ["handle": "new", "worktreeId": workspace.worktreeId, "executionHostId": "remote"]]]
        XCTAssertThrowsError(try OrcaCreationReceipt.decode(data(remote), kind: .terminal, workspace: workspace))
        for surface in ["structured", "terminal"] {
            let response: [String: Any] = ["ok": true, "result": ["worktreeId": workspace.worktreeId, "outcome": ["kind": surface, "handle": "new"]]]
            if surface == "terminal" { XCTAssertNoThrow(try OrcaCreationReceipt.decode(data(response), kind: .codex, workspace: workspace)) }
            else { XCTAssertThrowsError(try OrcaCreationReceipt.decode(data(response), kind: .codex, workspace: workspace)) }
        }
        XCTAssertThrowsError(try OrcaCreationReceipt.decode(Data("{}".utf8), kind: .terminal, workspace: workspace))
    }
    func testLiveReceiptResolutionCannotPickAnExistingNeighbor() throws {
        let receipt = try OrcaCreationReceipt.decode(data(["ok": true, "result": ["terminal": ["handle": "new", "worktreeId": workspace.worktreeId]]]), kind: .terminal, workspace: workspace)
        func inventory(_ handle: String, host: String = "local") throws -> OrcaSessionInventory {
            try .decode(data(["ok": true, "result": ["hostScope": ["hostIds": ["local", "remote"]], "terminals": [["handle": handle, "worktreeId": workspace.worktreeId, "tabId": "t", "leafId": "p", "executionHostId": host, "connected": true]]]]))
        }
        XCTAssertEqual(try receipt.resolve(in: inventory("new"), workspace: workspace).handle, "new")
        XCTAssertThrowsError(try receipt.resolve(in: inventory("neighbor"), workspace: workspace))
        XCTAssertThrowsError(try receipt.resolve(in: inventory("new", host: "remote"), workspace: workspace))
    }
    func testSavedCommandScopeAndArgumentsArePreserved() throws {
        let saved = try shortcut(["id": "s", "label": "My Agent", "command": "MY_FLAG=1 my-agent --model 'x'\nnext", "appendEnter": false,
                                  "scope": ["type": "repo", "repoId": "repo"]])
        XCTAssertTrue(saved.isApplicable(to: workspace))
        let args = saved.arguments(in: workspace)
        XCTAssertTrue(args.contains("MY_FLAG=1 my-agent --model 'x'; next"))
        XCTAssertEqual(args[args.firstIndex(of: "--worktree")! + 1], "id:repo::/path")
        XCTAssertFalse(saved.isApplicable(to: .init(hostId: "local", worktreeId: "folder:x", name: "x", groupName: "x")))
    }
    func testPromptShortcutUsesOrcaAgentLaunchRatherThanShellQuoting() throws {
        let saved = try shortcut(["id": "s", "label": "Review", "action": "agent-prompt", "agent": "codex", "prompt": "Review $(unchanged)\nsecond line"])
        XCTAssertTrue(saved.isApplicable(to: workspace))
        let args = saved.arguments(in: workspace)
        XCTAssertEqual(Array(args.prefix(2)), ["agent", "launch"])
        XCTAssertTrue(args.contains("Review $(unchanged)\nsecond line"))
        XCTAssertEqual(args[args.firstIndex(of: "--surface")! + 1], "terminal")
        let empty = try shortcut(["id": "e", "label": "Empty", "command": " "])
        XCTAssertFalse(empty.isApplicable(to: workspace))
    }
    func testEmptyWorkspaceHasStructuredCreationTargetAndSurvivesRefresh() throws {
        let inventory = try OrcaSessionInventory.decode(data(["ok": true, "result": ["terminals": [], "hostScope": ["hostIds": ["local"]]]]))
        let groups = SessionCatalog.groups(in: inventory, metadata: [
            .init(kind: "group", id: "g", name: "Project"),
            .init(kind: "folder", id: "empty", name: "Empty", group: "g", host: "local")])
        var selection = SessionSelection(groups: groups)
        let group = try XCTUnwrap(groups.first { $0.name == "Project" })
        selection.selectGroup(group.id)
        selection.selectWorkspace(try XCTUnwrap(group.workspaces.first?.id))
        XCTAssertEqual(selection.creationWorkspace?.worktreeId, "folder:empty")
        selection.refresh(groups)
        XCTAssertEqual(selection.creationWorkspace?.worktreeId, "folder:empty")
        XCTAssertTrue(try XCTUnwrap(selection.creationWorkspace).canCreate)
    }
    func testRemoteAndFloatingCreationAreRefused() {
        XCTAssertFalse(OrcaWorkspaceTarget(hostId: "remote", worktreeId: "w", name: "w", groupName: "g").canCreate)
        XCTAssertFalse(OrcaWorkspaceTarget(hostId: "local", worktreeId: "global-floating-terminal", name: "w", groupName: "g").canCreate)
    }
}
