import XCTest
@testable import PadPilotCore

final class InputWriterTests: XCTestCase {

    private let sample = """
    input:
      deadzone: 0.20          # 摇杆死区
      holdMs: 250

    bindings:
      a: { action: hotkey, keys: "return" }
    """

    func test_替换已有的值并保留行尾注释() throws {
        let out = try InputWriter.setValue(in: sample, key: "deadzone", value: 0.25)
        XCTAssertTrue(out.contains("deadzone: 0.25"))
        XCTAssertTrue(out.contains("# 摇杆死区"), "行尾注释不该被冲掉")
        XCTAssertTrue(out.contains("holdMs: 250"))
    }

    func test_新增的值插进input段而不是别处() throws {
        let out = try InputWriter.setValue(in: sample, key: "mouseSpeed", value: 1800)
        XCTAssertTrue(out.contains("  mouseSpeed: 1800"))
        // 必须落在 input 段内，不能跑到 bindings 后面
        let inputIdx = out.range(of: "input:")!.lowerBound
        let bindingsIdx = out.range(of: "bindings:")!.lowerBound
        let speedIdx = out.range(of: "mouseSpeed")!.lowerBound
        XCTAssertTrue(speedIdx > inputIdx && speedIdx < bindingsIdx)
        XCTAssertNoThrow(try ConfigLoader.load(yaml: out))
    }

    func test_整数不写成小数() throws {
        let out = try InputWriter.setValue(in: sample, key: "mouseSpeed", value: 1500.0)
        XCTAssertTrue(out.contains("mouseSpeed: 1500"))
        XCTAssertFalse(out.contains("1500.00"))
    }

    func test_小数保留两位() throws {
        let out = try InputWriter.setValue(in: sample, key: "mouseCurve", value: 2.25)
        XCTAssertTrue(out.contains("mouseCurve: 2.25"))
    }

    func test_连续写入后仍能解析且值正确() throws {
        var text = sample
        text = try InputWriter.setValue(in: text, key: "mouseSpeed", value: 2200)
        text = try InputWriter.setValue(in: text, key: "mouseCurve", value: 1.5)
        text = try InputWriter.setValue(in: text, key: "mouseSpeed", value: 900)
        let config = try ConfigLoader.load(yaml: text)
        XCTAssertEqual(config.input.mouseSpeed, 900)
        XCTAssertEqual(config.input.mouseCurve, 1.5)
    }

    func test_超范围的值会被配置校验挡住() throws {
        let text = try InputWriter.setValue(in: sample, key: "mouseSpeed", value: 99999)
        XCTAssertThrowsError(try ConfigLoader.load(yaml: text))
    }
}

extension InputWriterTests {
    /// mouseStick 这类枚举值走 setString，不能被格式化成数字
    func testSetStringReplacesInPlaceAndKeepsComment() throws {
        let yaml = """
        input:
          deadzone: 0.20
          mouseStick: right       # 哪根摇杆管鼠标
        """
        let out = try InputWriter.setString(in: yaml, key: "mouseStick", value: "left")
        XCTAssertTrue(out.contains("mouseStick: left"), "值要被替换")
        XCTAssertTrue(out.contains("# 哪根摇杆管鼠标"), "行尾注释要保留")
        XCTAssertTrue(out.contains("deadzone: 0.20"), "别的键不许动")
    }

    func testSetStringAppendsWhenKeyMissing() throws {
        let yaml = """
        input:
          deadzone: 0.20
        """
        let out = try InputWriter.setString(in: yaml, key: "mouseStick", value: "left")
        XCTAssertTrue(out.contains("mouseStick: left"))
    }
}
