import XCTest
@testable import PadPilotCore

final class SessionCatalogTests: XCTestCase {
    private func inventory(_ terminals: [[String: Any]]) throws -> OrcaSessionInventory {
        let data = try JSONSerialization.data(withJSONObject: ["ok": true, "result": [
            "terminals": terminals, "hostScope": ["hostIds": ["local", "remote"]], "truncated": false
        ]])
        return try .decode(data)
    }

    private func terminal(_ id: String, workspace: String = "folder:one", host: String = "local",
                          title: String = "Session", output: Double = 0) -> [String: Any] {
        ["handle": id, "worktreeId": workspace, "tabId": id, "leafId": "pane-" + id,
         "executionHostId": host, "title": title, "connected": true, "lastOutputAt": output]
    }

    func testGroupsUseOrcaIdentityAndKeepSameNamedGroupsSeparate() throws {
        let metadata = [SessionMetadata(kind: "group", id: "g1", name: "Work"),
                        SessionMetadata(kind: "group", id: "g2", name: "Work"),
                        SessionMetadata(kind: "folder", id: "one", name: "First", group: "g1", host: "local"),
                        SessionMetadata(kind: "folder", id: "two", name: "Second", group: "g2", host: "local")]
        let groups = SessionCatalog.groups(in: try inventory([terminal("a"), terminal("b", workspace: "folder:two")]), metadata: metadata)
        XCTAssertEqual(groups.dropFirst().count, 2)
        XCTAssertNotEqual(groups[1].id, groups[2].id)
        XCTAssertEqual(Set(groups.dropFirst().map(\.name)), ["Work"])
    }

    func testRecentUsesFocusTimeAndKeepsCurrentVisible() throws {
        let metadata = [SessionMetadata(kind: "tab", workspace: "folder:one", tab: "a", usedAt: 100),
                        SessionMetadata(kind: "tab", workspace: "folder:one", tab: "b", usedAt: 200),
                        SessionMetadata(kind: "active", workspace: "folder:one", host: "local", tab: "b")]
        let groups = SessionCatalog.groups(in: try inventory([terminal("a", output: 99999999), terminal("b")]), metadata: metadata, now: 300)
        XCTAssertEqual(groups.first?.entries.map(\.id.tabId), ["b", "a"])
        XCTAssertEqual(groups.first?.entries.first?.lastUsed, 200)
    }

    func testLocalHistorySurvivesRenameAndHandleChangeAndCannotCrossHosts() throws {
        let target = OrcaSessionTarget(worktreeId: "folder:one", tabId: "a", leafId: "pane-a", hostId: "local")
        var recent = SessionHistory()
        recent.record(target, at: 200)
        let groups = SessionCatalog.groups(in: try inventory([terminal("a", title: "Renamed"), terminal("a", host: "remote")]), history: recent, now: 300)
        XCTAssertEqual(groups[0].entries.count, 1)
        XCTAssertEqual(groups[0].entries.first?.name, "Renamed")
        XCTAssertEqual(groups[0].entries.first?.id.hostId, "local")
        XCTAssertEqual(try JSONDecoder().decode(SessionHistory.self, from: JSONEncoder().encode(recent)), recent)
    }

    func testUnknownWorkspaceAndHostNeverInheritAnotherGroupsName() throws {
        let metadata = [SessionMetadata(kind: "folder", id: "one", name: "Local", group: "g1", host: "local"),
                        SessionMetadata(kind: "group", id: "g1", name: "Private")]
        let groups = SessionCatalog.groups(in: try inventory([terminal("a", host: "remote"), terminal("b", workspace: "folder:missing")]), metadata: metadata)
        let populated = groups.dropFirst().filter { !$0.entries.isEmpty }
        XCTAssertFalse(populated.contains { $0.name == "Private" })
        XCTAssertEqual(populated.count, 2)
    }

    func testHistoryDeduplicatesAndBoundsItsSize() {
        var history = SessionHistory()
        for i in 0..<150 {
            history.record(.init(worktreeId: "w", tabId: "\(i)", leafId: "p", hostId: "local"), at: Double(i + 1))
        }
        let latest = history.visits[0].target
        history.record(latest, at: 200)
        XCTAssertEqual(history.visits.count, 100)
        XCTAssertEqual(history.visits.first?.usedAt, 200)
    }

    func testSelectionSnapshotAndMovementStayBoundToIdentity() throws {
        let groups = SessionCatalog.groups(in: try inventory([terminal("a"), terminal("b")]))
        var selection = SessionSelection(groups: groups)
        selection.moveGroup(1)
        selection.moveRow(1)
        XCTAssertEqual(selection.selected?.id.tabId, "b")
        selection.moveRow(999)
        XCTAssertEqual(selection.selected?.id.tabId, "b")
        selection.search = "no match"
        XCTAssertNil(selection.selected)
        selection.search = "Session"
        XCTAssertEqual(selection.entries.count, 2)
        XCTAssertEqual(selection.groups, groups)
    }

    func testInputConfirmsOnceAndThrottlesStickNavigation() {
        var input = SessionSelectionInput()
        XCTAssertEqual(input.handle(.tap(.a), at: 0), .confirm)
        XCTAssertNil(input.handle(.holdEnded(.a), at: 0.1))
        XCTAssertEqual(input.handle(.tap(.b), at: 0.2), .cancel)
        XCTAssertEqual(input.handle(.stickMoved(.left, x: 1, y: 0), at: 1), .group(1))
        XCTAssertNil(input.handle(.stickMoved(.left, x: 1, y: 0), at: 1.1))
        XCTAssertEqual(input.handle(.stickMoved(.left, x: 1, y: 0), at: 1.5), .group(1))
        XCTAssertNil(input.handle(.stickMoved(.right, x: 1, y: 0), at: 2))
        XCTAssertNil(input.handle(.stickCentered(.left), at: 2.1))
        XCTAssertEqual(input.handle(.stickMoved(.left, x: 0, y: -1), at: 2.2), .row(1))
    }

    func testQuickSelectionActionRoundTripsAndShoulderReleaseDoesNotConfirm() throws {
        let yaml = "bindings:\n  l1:\n    hold: \(BindingWriter.render(.showSessionPicker))\n"
        let config = try ConfigLoader.load(yaml: yaml)
        let router = Router(config: config)
        XCTAssertEqual(router.handle(.holdBegan(.l1)), [.perform(.showSessionPicker)])
        XCTAssertTrue(router.handle(.holdEnded(.l1)).isEmpty)
    }

    func testPreviousTargetRetainsIdentityEvenWithEqualNamesOutsideFavorites() throws {
        let entries = SessionCatalog.groups(in: try inventory([terminal("a"), terminal("b")]))[1].entries
        var position = SessionPosition()
        position.record(entries[0].target)
        position.record(entries[1].target)
        XCTAssertEqual(position.previousTarget?.orca?.tabId, "a")
        XCTAssertEqual(position.currentTarget?.orca?.tabId, "b")
        XCTAssertEqual(try JSONDecoder().decode(SessionPosition.self, from: JSONEncoder().encode(position)), position)
    }

    func testOldPositionDataStillLoadsAndRenameDoesNotReplacePreviousTarget() throws {
        var position = try JSONDecoder().decode(SessionPosition.self, from: Data(#"{"current":"Legacy","previous":"Before"}"#.utf8))
        XCTAssertEqual(position.current, "Legacy")
        let a = WindowTarget(label: "A", app: "app", titlePattern: "one")
        position.record(a)
        position.record(WindowTarget(label: "Renamed", app: "app", titlePattern: "one"))
        XCTAssertEqual(position.previous, "Legacy")
        XCTAssertEqual(position.current, "Renamed")
    }

    func testInvalidVisitTimesCannotTakeOverRecentList() throws {
        let metadata = [SessionMetadata(kind: "tab", workspace: "folder:one", tab: "a", usedAt: 99999999)]
        let groups = SessionCatalog.groups(in: try inventory([terminal("a")]), metadata: metadata, now: 1000)
        XCTAssertTrue(groups[0].entries.isEmpty)
        XCTAssertEqual(groups[1].entries.count, 1)
    }

    func testCurrentSessionCannotDisappearBehindRecentLimit() throws {
        let terminals = (0..<12).map { terminal("t\($0)") }
        var metadata = (0..<12).map { SessionMetadata(kind: "tab", workspace: "folder:one", tab: "t\($0)", usedAt: Double(100 + $0)) }
        metadata.append(SessionMetadata(kind: "active", workspace: "folder:one", host: "local", tab: "t0"))
        let groups = SessionCatalog.groups(in: try inventory(terminals), metadata: metadata, now: 300)
        XCTAssertEqual(groups[0].entries.count, 10)
        XCTAssertTrue(groups[0].entries.contains { $0.id.tabId == "t0" })
    }

    func testFavoriteAliasDoesNotHideActualOrcaTitle() throws {
        let favorite = WindowTarget(label: "Current conversation", app: OrcaSessionTarget.bundleId, titlePattern: nil,
            orca: .init(worktreeId: "folder:one", tabId: "a", leafId: "pane-a", hostId: "local"))
        let groups = SessionCatalog.groups(in: try inventory([terminal("a", title: "Live Orca title")]), favorites: [favorite])
        XCTAssertEqual(groups[1].entries.first?.name, "Live Orca title")
        var selection = SessionSelection(groups: groups)
        selection.search = "Current conversation"
        XCTAssertEqual(selection.entries.count, 1)
    }

    func testProjectContainsNamedWorkspacesIncludingEmptyOnes() throws {
        let metadata = [SessionMetadata(kind: "group", id: "g", name: "Work"),
                        SessionMetadata(kind: "folder", id: "one", name: "Build", group: "g", host: "local"),
                        SessionMetadata(kind: "folder", id: "two", name: "Review", group: "g", host: "local"),
                        SessionMetadata(kind: "folder", id: "empty", name: "New workspace", group: "g", host: "local")]
        let groups = SessionCatalog.groups(in: try inventory([terminal("a"), terminal("b", workspace: "folder:two")]), metadata: metadata)
        XCTAssertEqual(Set(groups[1].workspaces.map(\.name)), ["Build", "Review", "New workspace"])
        var selection = SessionSelection(groups: groups)
        selection.selectGroup(groups[1].id)
        selection.selectWorkspace(groups[1].workspaces.first { $0.name == "Review" }!.id)
        XCTAssertEqual(selection.entries.map(\.id.tabId), ["b"])
        selection.moveWorkspace(1)
        XCTAssertEqual(selection.sections.first?.name, "New workspace")
        XCTAssertTrue(selection.entries.isEmpty)
    }

    func testRefreshUpdatesTitlesAndAppendsRowsWithoutMovingSelection() throws {
        let initial = SessionCatalog.groups(in: try inventory([terminal("a", title: "A"), terminal("b", title: "B")]))
        var selection = SessionSelection(groups: initial)
        selection.moveGroup(1)
        selection.moveRow(1)
        let fresh = SessionCatalog.groups(in: try inventory([terminal("c", title: "First"), terminal("b", title: "Changed"), terminal("a", title: "Z")] ))
        selection.refresh(fresh)
        XCTAssertEqual(selection.entries.map(\.id.tabId), ["a", "b", "c"])
        XCTAssertEqual(selection.selected?.name, "Changed")
        XCTAssertEqual(selection.selected?.id.tabId, "b")
    }

    func testClosedSelectedSessionBecomesUnavailableInsteadOfSelectingAnother() throws {
        let initial = SessionCatalog.groups(in: try inventory([terminal("a"), terminal("b")]))
        var selection = SessionSelection(groups: initial)
        selection.moveGroup(1)
        selection.refresh(SessionCatalog.groups(in: try inventory([terminal("b")])))
        XCTAssertEqual(selection.selected?.id.tabId, "a")
        XCTAssertEqual(selection.selected?.isAvailable, false)
        selection.moveRow(1)
        XCTAssertEqual(selection.selected?.id.tabId, "b")
        XCTAssertEqual(selection.selected?.isAvailable, true)
    }
}
