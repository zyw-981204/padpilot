import XCTest
@testable import PadPilotCore

final class HUDWriterTests: XCTestCase {

    func testReplacesInPlaceAndKeepsComment() throws {
        let yaml = """
        hud:
          enabled: false     # 会话状态 HUD
          corner: topRight
        """
        let out = try HUDWriter.setEnabled(in: yaml, enabled: true)
        XCTAssertTrue(out.contains("enabled: true"))
        XCTAssertTrue(out.contains("# 会话状态 HUD"), "行尾注释要保留")
        XCTAssertTrue(out.contains("corner: topRight"), "同段的其它键不许动")
        XCTAssertFalse(out.contains("enabled: false"))
    }

    func testAppendsSectionWhenMissing() throws {
        let yaml = "input:\n  deadzone: 0.20\n"
        let out = try HUDWriter.setEnabled(in: yaml, enabled: true)
        XCTAssertTrue(out.contains("hud:"))
        XCTAssertTrue(out.contains("  enabled: true"))
        XCTAssertTrue(out.contains("deadzone: 0.20"))
        // 补出来的段自己要能解析回去
        XCTAssertEqual(try ConfigLoader.load(yaml: out).hud.enabled, true)
    }

    func testAppendsKeyWhenSectionExistsWithoutIt() throws {
        let yaml = "hud:\n  corner: bottomLeft\n"
        let out = try HUDWriter.setEnabled(in: yaml, enabled: true)
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertTrue(config.hud.enabled)
        XCTAssertEqual(config.hud.corner, .bottomLeft)
    }

    /// hud 后面还有别的顶层段时，不能把 enabled 插到别人家里去
    func testDoesNotLeakIntoNextSection() throws {
        let yaml = """
        hud:
          corner: topLeft

        input:
          deadzone: 0.20
        """
        let out = try HUDWriter.setEnabled(in: yaml, enabled: true)
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertTrue(config.hud.enabled)
        XCTAssertEqual(config.input.deadzone, 0.20)
        XCTAssertEqual(config.hud.corner, .topLeft)
    }

    func testRoundTripFalse() throws {
        let yaml = "hud:\n  enabled: true\n"
        let out = try HUDWriter.setEnabled(in: yaml, enabled: false)
        XCTAssertFalse(try ConfigLoader.load(yaml: out).hud.enabled)
    }
}
