import XCTest
import AppKit
@testable import PerlerApp

/// T19：菜单命令 / 快捷键表 / 通知映射 / 空格对比 gate（不依赖 UI 运行）
final class ShortcutTests: XCTestCase {

    func testAppCommandCoverage() {
        XCTAssertEqual(AppCommand.allCases.count, 8)
        let expected: Set<String> = [
            "openImage", "generate", "cancelGenerate", "exportPNG",
            "exportPDF", "zoomIn", "zoomOut", "resetView",
        ]
        XCTAssertEqual(Set(AppCommand.allCases.map { $0.rawValue }), expected)
    }

    func testShortcutTableCoversEveryCommand() {
        XCTAssertEqual(AppShortcuts.specs.count, AppCommand.allCases.count)
        for command in AppCommand.allCases {
            XCTAssertNotNil(AppShortcuts.spec(for: command), "missing shortcut for \(command)")
        }
        let signatures = AppShortcuts.specs.map { "\($0.key)-\($0.modifiers.rawValue)" }
        XCTAssertEqual(Set(signatures).count, signatures.count, "duplicate shortcut binding")
    }

    func testExpectedShortcutMapping() {
        XCTAssertEqual(AppShortcuts.spec(for: .openImage)?.key, "o")
        XCTAssertEqual(AppShortcuts.spec(for: .generate)?.key, "g")
        XCTAssertEqual(AppShortcuts.spec(for: .cancelGenerate)?.key, ".")
        XCTAssertEqual(AppShortcuts.spec(for: .exportPNG)?.key, "e")
        XCTAssertEqual(AppShortcuts.spec(for: .exportPDF)?.key, "e")
        XCTAssertEqual(AppShortcuts.spec(for: .zoomIn)?.key, "=")
        XCTAssertEqual(AppShortcuts.spec(for: .zoomOut)?.key, "-")
        XCTAssertEqual(AppShortcuts.spec(for: .resetView)?.key, "0")

        for spec in AppShortcuts.specs {
            XCTAssertTrue(spec.modifiers.contains(.command),
                          "\(spec.command) 必须是 ⌘ 菜单快捷键")
        }
        XCTAssertTrue(AppShortcuts.spec(for: .exportPDF)?.modifiers.contains(.shift) ?? false,
                      "导出 PDF 必须是 ⇧⌘E")
        XCTAssertFalse(AppShortcuts.spec(for: .exportPNG)?.modifiers.contains(.shift) ?? true,
                       "导出 PNG 必须是 ⌘E")
    }

    func testNotificationMappingRoundTrip() {
        for command in AppCommand.allCases {
            let note = Notification(name: .perlerCommand, object: nil,
                                    userInfo: PerlerCommandCenter.userInfo(for: command))
            XCTAssertEqual(PerlerCommandCenter.command(from: note), command)
        }
        let bogus = Notification(name: .perlerCommand, object: nil,
                                 userInfo: ["action": "noSuchCommand"])
        XCTAssertNil(PerlerCommandCenter.command(from: bogus))
        XCTAssertNil(PerlerCommandCenter.command(
            from: Notification(name: .perlerCommand, object: nil)))
    }

    func testSpaceCompareGate() {
        let none: NSEvent.ModifierFlags = []
        XCTAssertTrue(SpaceCompareGate.shouldHandle(
            keyCode: 49, flags: none, isTextInput: false, isModal: false, hasChart: true))
        XCTAssertTrue(SpaceCompareGate.shouldHandle(
            keyCode: 49, flags: [.shift], isTextInput: false, isModal: false, hasChart: true))

        XCTAssertFalse(SpaceCompareGate.shouldHandle(
            keyCode: 49, flags: none, isTextInput: true, isModal: false, hasChart: true),
            "文本输入态不能触发空格对比")
        XCTAssertFalse(SpaceCompareGate.shouldHandle(
            keyCode: 49, flags: none, isTextInput: false, isModal: true, hasChart: true),
            "弹窗态不能触发空格对比")
        XCTAssertFalse(SpaceCompareGate.shouldHandle(
            keyCode: 49, flags: none, isTextInput: false, isModal: false, hasChart: false),
            "无图纸时不能触发")
        for modifier in [NSEvent.ModifierFlags.command, .option, .control] {
            XCTAssertFalse(SpaceCompareGate.shouldHandle(
                keyCode: 49, flags: modifier, isTextInput: false,
                isModal: false, hasChart: true),
                "带 \(modifier) 不处理空格")
        }
        XCTAssertFalse(SpaceCompareGate.shouldHandle(
            keyCode: 13, flags: none, isTextInput: false, isModal: false, hasChart: true))
    }

    func testMenuTitlesAndDisplayShortcuts() {
        for command in AppCommand.allCases {
            XCTAssertFalse(command.displayName.isEmpty)
        }
        XCTAssertEqual(AppShortcuts.spec(for: .openImage)?.displayShortcut, "⌘O")
        XCTAssertEqual(AppShortcuts.spec(for: .exportPDF)?.displayShortcut, "⇧⌘E")
    }
}
