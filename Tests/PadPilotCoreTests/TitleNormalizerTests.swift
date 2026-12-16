import XCTest
@testable import PadPilotCore

final class TitleNormalizerTests: XCTestCase {

    func test_浏览器内存提示不是标签标题的一部分() {
        XCTAssertEqual(TitleNormalizer.chromiumTabTitle("工作会话 - 内存用量 - 18.6 MB"), "工作会话")
        XCTAssertEqual(TitleNormalizer.chromiumTabTitle("工作会话 - 内存用量高 - 1.3 GB"), "工作会话")
        XCTAssertEqual(TitleNormalizer.chromiumTabTitle("Memory usage dashboard"), "Memory usage dashboard")
    }

    func test_剥掉开头会变的状态字符() {
        // 终端跑 agent 时开头是循环变化的 spinner，是实测踩到的失配根因
        XCTAssertEqual(TitleNormalizer.strip("◐ ShanWan Q37Pro 使用指南"), "ShanWan Q37Pro 使用指南")
        XCTAssertEqual(TitleNormalizer.strip("◑ ShanWan Q37Pro 使用指南"), "ShanWan Q37Pro 使用指南")
        XCTAssertEqual(TitleNormalizer.strip("✳ 个人记忆系统调研"), "个人记忆系统调研")
    }

    func test_没有状态字符时原样返回() {
        XCTAssertEqual(TitleNormalizer.strip("任务开发"), "任务开发")
        XCTAssertEqual(TitleNormalizer.strip("Google Chrome"), "Google Chrome")
    }

    func test_路径类前缀不被剥掉() {
        XCTAssertEqual(TitleNormalizer.strip("~/Projects/demo"), "~/Projects/demo")
        XCTAssertEqual(TitleNormalizer.strip("/usr/local"), "/usr/local")
        XCTAssertEqual(TitleNormalizer.strip("[main] repo"), "[main] repo")
    }

    func test_spinner变化不影响匹配() {
        // 同一个 tab，spinner 在两帧之间不同，必须都能命中
        for glyph in ["◐", "◓", "◑", "◒", "✳"] {
            XCTAssertTrue(
                TitleNormalizer.matches(title: "\(glyph) 个人记忆系统调研", pattern: "个人记忆系统调研"),
                "spinner \(glyph) 时失配了")
        }
    }

    func test_模式自身带状态字符也能命中() {
        // 绑定时如果不小心把 spinner 一起存进配置，也不该失效
        XCTAssertTrue(TitleNormalizer.matches(title: "✳ 个人记忆系统调研", pattern: "◐ 个人记忆系统调研"))
    }

    func test_非法正则退化成子串包含而不是整条失效() {
        XCTAssertTrue(TitleNormalizer.matches(title: "build (debug)", pattern: "(debug"))
    }

    func test_不命中的情况() {
        XCTAssertFalse(TitleNormalizer.matches(title: "✳ 任务开发", pattern: "个人记忆"))
        XCTAssertFalse(TitleNormalizer.matches(title: "任务开发", pattern: ""))
    }

    func test_正则起止锚点不能被当作状态字符删除() {
        XCTAssertTrue(TitleNormalizer.matches(title: "◐ task", pattern: "^task$"))
        XCTAssertFalse(TitleNormalizer.matches(title: "wrong task", pattern: "^task$"))
        XCTAssertFalse(TitleNormalizer.matches(title: "task extra", pattern: "^task$"))
    }

    func test_扫描转义后的标题能精确匹配自己() {
        for title in ["[main] repo", "(debug) test", #"\project\task"#, "A+B?", "任务 $1"] {
            let pattern = "^" + NSRegularExpression.escapedPattern(for: title) + "$"
            XCTAssertTrue(TitleNormalizer.matches(title: title, pattern: pattern), title)
            XCTAssertFalse(TitleNormalizer.matches(title: "other " + title, pattern: pattern), title)
        }
    }
}
