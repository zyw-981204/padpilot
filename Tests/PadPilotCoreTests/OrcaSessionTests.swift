import XCTest
@testable import PadPilotCore

final class OrcaSessionTests: XCTestCase {
    private let identity = OrcaSessionTarget(worktreeId: "workspace-1", tabId: "tab-1", leafId: "pane-1", hostId: "local")

    private func inventory(handle: String = "term-new", title: String = "Renamed", extra: String = "", truncated: Bool = false) throws -> OrcaSessionInventory {
        let json = """
        {"ok":true,"result":{"terminals":[{"handle":"\(handle)","worktreeId":"workspace-1","tabId":"tab-1","leafId":"pane-1","executionHostId":"local","connected":true,"orphaned":false,"title":"\(title)","agentIdentity":"codex"}\(extra)],"hostScope":{"hostIds":["local"],"omittedHostIds":[]},"truncated":\(truncated)}}
        """
        return try OrcaSessionInventory.decode(Data(json.utf8))
    }

    func testRenameAndNewRuntimeHandleKeepTheSameSession() throws {
        let live = try inventory(handle: "term-after-restart", title: "New title")
        XCTAssertEqual(try live.resolve(identity).handle, "term-after-restart")
    }

    func testCustomPaneNameTakesPriorityOverProcessTitle() throws {
        let raw = #"{"ok":true,"result":{"terminals":[{"handle":"a","worktreeId":"w","tabId":"t","leafId":"p","executionHostId":"local","connected":true,"title":"/usr/bin/printf","paneTitle":"PadPilot 切换测试","worktreePath":""}],"hostScope":{"hostIds":["local"]},"truncated":false}}"#
        let terminal = try XCTUnwrap(OrcaSessionInventory.decode(Data(raw.utf8)).selectable.first)
        XCTAssertEqual(terminal.displayName, "PadPilot 切换测试")
        XCTAssertEqual(terminal.detail, "终端")
    }

    func testMissingSessionDoesNotFallBackToAnotherPane() throws {
        let different = OrcaSessionTarget(worktreeId: "workspace-1", tabId: "tab-1", leafId: "other-pane", hostId: "local")
        XCTAssertThrowsError(try inventory().resolve(different))
    }

    func testDuplicateIdentitiesAreRejected() throws {
        let duplicate = #",{"handle":"other","worktreeId":"workspace-1","tabId":"tab-1","leafId":"pane-1","executionHostId":"local","connected":true}"#
        XCTAssertThrowsError(try inventory(extra: duplicate).resolve(identity))
    }

    func testUnknownHostOrClosedTerminalIsNotSelectable() throws {
        let raw = #"{"ok":true,"result":{"terminals":[{"handle":"a","worktreeId":"w","tabId":"t","leafId":"p","connected":true},{"handle":"b","worktreeId":"w","tabId":"t","leafId":"p","executionHostId":"local","connected":false}],"hostScope":{"hostIds":["local"]},"truncated":false}}"#
        XCTAssertTrue(try OrcaSessionInventory.decode(Data(raw.utf8)).selectable.isEmpty)
    }

    func testIncompleteListingIsNotEvidenceThatMissingSessionClosed() throws {
        let missing = OrcaSessionTarget(worktreeId: "missing", tabId: "t", leafId: "p", hostId: "local")
        XCTAssertThrowsError(try inventory(truncated: true).resolve(missing)) { error in
            XCTAssertEqual(error as? OrcaSessionError, .incompleteListing)
        }
    }

    func testSwitchReceiptMustConfirmTheExactDestination() throws {
        let terminal = try inventory().resolve(identity)
        let success = #"{"ok":true,"result":{"focus":{"handle":"term-new","tabId":"tab-1","worktreeId":"workspace-1","navigated":true}}}"#
        XCTAssertNoThrow(try OrcaSwitchReceipt.verify(Data(success.utf8), terminal: terminal))
        let skipped = success.replacingOccurrences(of: "true}}}", with: "false}}}")
        XCTAssertThrowsError(try OrcaSwitchReceipt.verify(Data(skipped.utf8), terminal: terminal))
        let other = success.replacingOccurrences(of: "tab-1", with: "tab-2")
        XCTAssertThrowsError(try OrcaSwitchReceipt.verify(Data(other.utf8), terminal: terminal))
        let noProof = success.replacingOccurrences(of: ",\"navigated\":true", with: "")
        XCTAssertThrowsError(try OrcaSwitchReceipt.verify(Data(noProof.utf8), terminal: terminal))
    }

    func testOrcaBindingRoundTripsWithoutPersistingRuntimeHandle() throws {
        let target = WindowTarget(label: "Work", app: OrcaSessionTarget.bundleId, titlePattern: nil, orca: identity)
        let yaml = try MenuWriter.appendItem(in: "menus:\n  windows: []\n", menu: "windows", target: target)
        let config = try ConfigLoader.load(yaml: yaml)
        XCTAssertEqual(config.menus["windows"]?.first?.action, .activateWindow(target))
        XCTAssertFalse(yaml.contains("term-new"))
        let other = WindowTarget(label: "Work", app: OrcaSessionTarget.bundleId, titlePattern: nil,
                                 orca: .init(worktreeId: "workspace-1", tabId: "tab-2", leafId: "pane-1", hostId: "local"))
        XCTAssertFalse(WindowQueue.isSameTarget(target, other))
        XCTAssertNotEqual(WindowTargetIdentity(target), WindowTargetIdentity(other))
    }

    func testMalformedOrMixedBindingsFailInsteadOfOpeningTheApp() {
        for binding in ["orca: nope", "orca: { worktree: w, tab: t }", "title: x, orca: { worktree: w, tab: t, pane: p, host: local }"] {
            XCTAssertThrowsError(try ConfigLoader.load(yaml: "menus:\n  windows:\n    - { label: Test, app: com.stablyai.orca, \(binding) }\n"))
        }
    }
}
