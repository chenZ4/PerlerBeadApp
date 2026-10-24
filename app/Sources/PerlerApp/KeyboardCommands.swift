import SwiftUI
import AppKit

// ============================================================================
// KeyboardCommands.swift — 真正的 macOS 菜单级快捷键（T19）
// 根因：此前只有生成按钮上的 .keyboardShortcut("g")（无图时 disabled）与隐藏
// shortcutHost 的 ⌘=/⌘-/⌘0；⌘O/⌘E/⇧⌘E/⌘./ESC/空格全是“假提示”。
// 现在统一：菜单命令 → NotificationCenter.perlerCommand → ContentView 分发。
// ============================================================================

enum AppCommand: String, CaseIterable {
    case openImage
    case generate
    case cancelGenerate
    case exportPNG
    case exportPDF
    case zoomIn
    case zoomOut
    case resetView

    var displayName: String {
        switch self {
        case .openImage: return "打开图片"
        case .generate: return "生成图纸"
        case .cancelGenerate: return "取消生成"
        case .exportPNG: return "导出 PNG"
        case .exportPDF: return "导出 PDF"
        case .zoomIn: return "放大"
        case .zoomOut: return "缩小"
        case .resetView: return "实际大小 / 重置视图"
        }
    }
}

/// 菜单快捷键规格（单一来源：菜单构建与单测共用）
struct ShortcutSpec: Equatable {
    let command: AppCommand
    let key: String                 // 小写 key equivalent
    let modifiers: NSEvent.ModifierFlags

    var swiftUIModifiers: SwiftUI.EventModifiers {
        var result: SwiftUI.EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }

    var displayShortcut: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + key.uppercased()
    }
}

enum AppShortcuts {
    static let specs: [ShortcutSpec] = [
        ShortcutSpec(command: .openImage, key: "o", modifiers: [.command]),
        ShortcutSpec(command: .generate, key: "g", modifiers: [.command]),
        ShortcutSpec(command: .cancelGenerate, key: ".", modifiers: [.command]),
        ShortcutSpec(command: .exportPNG, key: "e", modifiers: [.command]),
        ShortcutSpec(command: .exportPDF, key: "e", modifiers: [.command, .shift]),
        ShortcutSpec(command: .zoomIn, key: "=", modifiers: [.command]),
        ShortcutSpec(command: .zoomOut, key: "-", modifiers: [.command]),
        ShortcutSpec(command: .resetView, key: "0", modifiers: [.command]),
    ]

    static func spec(for command: AppCommand) -> ShortcutSpec? {
        specs.first { $0.command == command }
    }
}

enum KeyTestRecorder {
    static var actions: [String] = []
    static var spaceEvents: [String] = []

    static func record(_ command: AppCommand) { actions.append(command.rawValue) }
    static func recordSpace(_ phase: String) { spaceEvents.append(phase) }
    static func reset() {
        actions.removeAll()
        spaceEvents.removeAll()
    }
}

extension Notification.Name {
    static let perlerCommand = Notification.Name("PerlerApp.command")
}

enum PerlerCommandCenter {
    static let actionKey = "action"

    static func userInfo(for command: AppCommand) -> [String: String] {
        [actionKey: command.rawValue]
    }

    @MainActor
    static func post(_ command: AppCommand) {
        NotificationCenter.default.post(name: .perlerCommand, object: nil,
                                        userInfo: userInfo(for: command))
    }

    static func command(from notification: Notification) -> AppCommand? {
        guard let raw = notification.userInfo?[actionKey] as? String else { return nil }
        return AppCommand(rawValue: raw)
    }
}

/// 转发到 ContentView 的菜单命令（File 菜单；保留 Edit/View 标准菜单）
struct KeyboardCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {}

        CommandGroup(after: .newItem) {
            Button("打开图片…") { PerlerCommandCenter.post(.openImage) }
                .keyboardShortcut("o", modifiers: .command)
            Button("生成图纸") { PerlerCommandCenter.post(.generate) }
                .keyboardShortcut("g", modifiers: .command)
            Button("取消生成") { PerlerCommandCenter.post(.cancelGenerate) }
                .keyboardShortcut(".", modifiers: .command)
            Divider()
            Button("导出 PNG…") { PerlerCommandCenter.post(.exportPNG) }
                .keyboardShortcut("e", modifiers: .command)
            Button("导出 PDF…") { PerlerCommandCenter.post(.exportPDF) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Divider()
            Button("放大") { PerlerCommandCenter.post(.zoomIn) }
                .keyboardShortcut("=", modifiers: .command)
            Button("缩小") { PerlerCommandCenter.post(.zoomOut) }
                .keyboardShortcut("-", modifiers: .command)
            Button("实际大小 / 重置视图") { PerlerCommandCenter.post(.resetView) }
                .keyboardShortcut("0", modifiers: .command)
        }
    }
}

// ============================================================================
// 空格按住对比原图：纯 gate（可单测）+ 本地 key monitor（NSViewRepresentable）
// ============================================================================

enum SpaceCompareGate {
    static let spaceKeyCode: UInt16 = 49

    /// 是否处理空格 key：无 ⌘/⌥/⌃、非文本输入态、无弹窗、有图纸
    static func shouldHandle(keyCode: UInt16,
                             flags: NSEvent.ModifierFlags,
                             isTextInput: Bool,
                             isModal: Bool,
                             hasChart: Bool) -> Bool {
        guard keyCode == spaceKeyCode, hasChart else { return false }
        guard !isTextInput, !isModal else { return false }
        let blocked: NSEvent.ModifierFlags = [.command, .option, .control]
        return flags.intersection(blocked).isEmpty
    }
}

/// 全局本地 keyDown/keyUp monitor：按住空格 = 显示原图，松开 = 回到效果
struct KeyStateCatcher: NSViewRepresentable {
    var isEnabled: Bool
    var onSpaceDown: () -> Void
    var onSpaceUp: () -> Void
    /// AppKit 对「⌘E / ⇧⌘E 同一 keyEquivalent」的菜单匹配会先命中 ⌘E；
    /// 在事件到达菜单前拦截 ⇧⌘E，派发到导出 PDF 命令（菜单项仍保留用于发现）。
    var onCommandShiftE: (() -> Void)? = nil
    /// ⇧⌘= 与 ⌘=（keyEquivalent "="）同理：先于菜单拦截，派发 zoomIn
    var onCommandShiftEquals: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        let view = SpaceCatcherView()
        view.isEnabled = isEnabled
        view.onSpaceDown = onSpaceDown
        view.onSpaceUp = onSpaceUp
        view.onCommandShiftE = onCommandShiftE
        view.onCommandShiftEquals = onCommandShiftEquals
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? SpaceCatcherView else { return }
        view.isEnabled = isEnabled
        view.onSpaceDown = onSpaceDown
        view.onSpaceUp = onSpaceUp
        view.onCommandShiftE = onCommandShiftE
        view.onCommandShiftEquals = onCommandShiftEquals
    }

    final class SpaceCatcherView: NSView {
        var isEnabled = false
        var onSpaceDown: (() -> Void)?
        var onSpaceUp: (() -> Void)?
        var onCommandShiftE: (() -> Void)?
        var onCommandShiftEquals: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                // ⇧⌘=（keyCode 24）：用户按 ⌘+ 时实际是 ⇧⌘=，派发 zoomIn
                if event.type == .keyDown,
                   event.keyCode == 24,
                   event.modifierFlags.contains(.command),
                   event.modifierFlags.contains(.shift) {
                    self.onCommandShiftEquals?()
                    return nil
                }
                // ⇧⌘E：先于菜单匹配拦截，避免被同 key 的 ⌘E（PNG）误命中
                if event.type == .keyDown,
                   event.keyCode == 14,
                   event.modifierFlags.contains(.command),
                   event.modifierFlags.contains(.shift) {
                    self.onCommandShiftE?()
                    return nil
                }
                let isTextInput = event.window?.firstResponder is NSTextView
                let isModal = event.window?.attachedSheet != nil || NSApp.modalWindow != nil
                let should = SpaceCompareGate.shouldHandle(
                    keyCode: event.keyCode,
                    flags: event.modifierFlags,
                    isTextInput: isTextInput,
                    isModal: isModal,
                    hasChart: self.isEnabled)
                guard should else { return event }
                if event.type == .keyDown {
                    if !event.isARepeat { self.onSpaceDown?() }
                } else {
                    self.onSpaceUp?()
                }
                return nil   // 消费空格，避免触发焦点按钮
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit { removeMonitor() }

        override var acceptsFirstResponder: Bool { false }
    }
}
