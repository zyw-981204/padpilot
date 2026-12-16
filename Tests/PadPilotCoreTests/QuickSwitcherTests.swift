import XCTest
@testable import PadPilotCore

final class QuickSwitcherTests: XCTestCase {
    private func app(_ id: String, _ name: String = "App") -> QuickApplicationEntry {
        .init(id: id, name: name, detail: "窗口", target: .init(label: name, app: id, titlePattern: nil))
    }
    func testShouldersChangePagesAndReleaseDoesNothing() {
        var input = QuickSwitcherInput()
        XCTAssertEqual(input.handle(.tap(.l1), at: 0), .page(-1))
        XCTAssertEqual(input.handle(.holdBegan(.r1), at: 0), .page(1))
        for button in [PadButton.a, .l1, .y] { XCTAssertNil(input.handle(.holdEnded(button), at: 0)) }
    }
    func testGroupWorkspaceAndCreationMappings() {
        var input = QuickSwitcherInput()
        let mappings: [(PadButton, QuickSwitcherCommand)] = [(.a, .confirm), (.b, .cancel), (.menu, .cancel),
            (.y, .create), (.dpadLeft, .group(-1)), (.dpadRight, .group(1)),
            (.l2, .workspace(-1)), (.r2, .workspace(1)), (.dpadDown, .row(1)), (.dpadUp, .row(-1))]
        for (button, command) in mappings {
            XCTAssertEqual(input.handle(.tap(button), at: 0), command)
            XCTAssertEqual(input.handle(.holdBegan(button), at: 0), command)
            XCTAssertNil(input.handle(.holdEnded(button), at: 0))
        }
    }
    func testStickRepeatAndCentering() {
        var input = QuickSwitcherInput()
        let event = PadEvent.stickMoved(.left, x: 0, y: -1)
        XCTAssertEqual(input.handle(event, at: 0), .row(1))
        XCTAssertNil(input.handle(event, at: 0.2))
        XCTAssertEqual(input.handle(event, at: 0.41), .row(1))
        XCTAssertNil(input.handle(event, at: 0.5))
        XCTAssertNil(input.handle(.stickCentered(.left), at: 0.51))
        XCTAssertEqual(input.handle(event, at: 0.52), .row(1))
    }
    func testRefreshPreservesIdentityRenameAndOrdering() {
        var selection = QuickApplicationSelection()
        selection.refresh([app("a"), app("b")]); selection.select("b")
        selection.refresh([app("b", "Renamed"), app("c"), app("a")])
        XCTAssertEqual(selection.entries.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(selection.selected?.name, "Renamed")
    }
    func testMissingSelectedEntryCannotBecomeNeighbor() {
        var selection = QuickApplicationSelection()
        selection.refresh([app("a"), app("b")]); selection.select("b")
        selection.refresh([app("a"), app("c")])
        XCTAssertEqual(selection.selected?.id, "b")
        XCTAssertEqual(selection.selected?.isAvailable, false)
        selection.moveRow(1); XCTAssertEqual(selection.selected?.id, "c")
        selection.refresh([app("a"), app("c")]); XCTAssertFalse(selection.entries.contains { $0.id == "b" })
    }
    func testSearchAndSameNamesDoNotMergeDistinctTargets() {
        var selection = QuickApplicationSelection()
        selection.refresh([app("a"), app("b"), app("c", "Other")])
        XCTAssertEqual(selection.entries.count, 3)
        selection.search = "other"; XCTAssertEqual(selection.selected?.id, "c")
        selection.search = "absent"; selection.moveRow(1); XCTAssertNil(selection.selected)
        selection.refresh([]); XCTAssertTrue(selection.entries.isEmpty)
    }
}
