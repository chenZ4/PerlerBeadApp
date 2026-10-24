import SwiftUI
import AppKit

/// 无 app bundle 启动（swift run / Xcode 直跑可执行文件）时，
/// 窗口不会成为 key window：输入框能点出焦点圈，但键盘输入会
/// 落到其它应用（终端/Xcode）。这里强制常规激活策略并激活应用。
///
/// 另提供两个仅用于 QA 截图的环境变量（不影响正常使用）：
///   PERLER_APPEARANCE = light | dark   强制外观
///   PERLER_WINDOW_SIZE = 1280x800      设置内容区尺寸
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        applyQAAppearance()
        applyQAWindowSize()
        if ProcessInfo.processInfo.environment["PERLER_KEYTEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.runKeyTest()
            }
        }
    }

    // MARK: - QA keytest（仅 PERLER_KEYTEST=1；验证菜单快捷键真实生效）

    private func runKeyTest() {
        guard let window = NSApp.windows.first(where: { $0.canBecomeKey && $0.isVisible }) else {
            print("[KEYTEST] error=no-key-window")
            fflush(stdout)
            NSApp.terminate(nil)
            return
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        KeyTestRecorder.reset()
        dumpMenuShortcuts()

        // 依次合成 8 个菜单快捷键（keyCode 按 ANSI 布局）
        let cases: [(String, String, UInt16, NSEvent.ModifierFlags)] = [
            ("openImage", "o", 31, [.command]),
            ("generate", "g", 5, [.command]),
            ("exportPNG", "e", 14, [.command]),
            ("exportPDF", "E", 14, [.command, .shift]),
            ("zoomIn", "=", 24, [.command]),
            ("zoomOut", "-", 27, [.command]),
            ("resetView", "0", 29, [.command]),
            ("cancelGenerate", ".", 47, [.command]),
            ("zoomInShiftEquals", "=", 24, [.command, .shift]),
        ]
        for (offset, item) in cases.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * Double(offset)) {
                print("[KEYTEST] post \(item.0) key=\(item.1) mods=\(item.3.rawValue)")
                fflush(stdout)
                // ⇧ 修饰时 characters 为大写，但菜单 keyEquivalent 用忽略修饰的小写字符
                let ignoring = item.3.contains(.shift) ? item.1.lowercased() : item.1
                guard let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: item.3,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil,
                    characters: item.1, charactersIgnoringModifiers: ignoring,
                    isARepeat: false, keyCode: item.2) else { return }
                NSApp.postEvent(event, atStart: false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * Double(cases.count) + 0.7) {
            let expected = ["openImage", "generate", "exportPNG", "exportPDF",
                            "zoomIn", "zoomOut", "resetView", "cancelGenerate",
                            "zoomIn"]
            let actual = KeyTestRecorder.actions
            let multisetOK = actual.sorted() == expected.sorted()
            let zoomInCount = actual.filter { $0 == "zoomIn" }.count
            print("[KEYTEST] assert actions=\(actual.count)/\(expected.count) multiset=\(multisetOK)")
            print("[KEYTEST] assert shiftEqualsZoomIn=\(zoomInCount == 2) zoomInCount=\(zoomInCount)")
            if !multisetOK {
                print("[KEYTEST] assert actual=\(actual)")
            }
            fflush(stdout)
            print("[KEYTEST] done")
            fflush(stdout)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NSApp.terminate(nil)
            }
        }
    }

    private func dumpMenuShortcuts() {
        guard let mainMenu = NSApp.mainMenu else {
            print("[KEYTEST] menu=<nil>")
            fflush(stdout)
            return
        }
        for item in mainMenu.items {
            guard let submenu = item.submenu else { continue }
            for entry in submenu.items where !entry.keyEquivalent.isEmpty {
                let mods = entry.keyEquivalentModifierMask
                var flags = ""
                if mods.contains(.control) { flags += "ctrl+" }
                if mods.contains(.option) { flags += "opt+" }
                if mods.contains(.shift) { flags += "shift+" }
                if mods.contains(.command) { flags += "cmd+" }
                print("[KEYTEST] menu \(item.title) > \(entry.title) key=\(entry.keyEquivalent) mods=\(flags)")
                fflush(stdout)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if let window = NSApp.windows.first(where: { $0.canBecomeKey }),
           !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func applyQAAppearance() {
        guard let style = ProcessInfo.processInfo.environment["PERLER_APPEARANCE"]?
            .lowercased() else { return }
        switch style {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
    }

    private func applyQAWindowSize() {
        guard let spec = ProcessInfo.processInfo.environment["PERLER_WINDOW_SIZE"] else { return }
        let parts = spec.lowercased().split(separator: "x")
        guard parts.count == 2,
              let w = Double(parts[0]), let h = Double(parts[1]),
              w > 400, h > 300 else { return }
        // 窗口可能晚于 applicationDidFinishLaunching 创建：重试直到找到内容窗口
        var attempts = 0
        func tryApply() {
            attempts += 1
            if let window = NSApp.windows.first(where: { $0.canBecomeKey && $0.isVisible }) {
                window.setContentSize(NSSize(width: w, height: h))
                window.center()
                window.title = "拼豆图纸"
                return
            }
            if attempts < 12 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { tryApply() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { tryApply() }
    }
}

@main
struct PerlerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1100, minHeight: 700)
                .background(Tok.paper)
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            KeyboardCommands()
        }
    }
}
