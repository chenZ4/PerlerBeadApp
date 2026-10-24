import AppKit
import SwiftUI

// T20：ESC 关闭 PDF 模式确认弹窗（自动化尝试；若合成事件不可用则转人工清单）
enum EscProbe {
    @MainActor
    static func run(_ s: ProbeSession) throws -> [String: Any] {
        var out: [String: Any] = [:]
        s.vm.setup()
        let ready = waitUntil(25) { !s.vm.palettes.isEmpty }
        out["engine_ready"] = ready
        guard ready else { return out }
        s.vm.gridW = "16"
        s.vm.gridH = "16"
        s.vm.cellSize = "20"
        PerlerCommandCenter.post(.generate)
        let done = waitUntil(120) { !s.vm.isBusy && s.vm.lastResult != nil }
        out["generated"] = done
        guard done else { return out }
        let windowsBefore = NSApp.windows.map { $0.className }
        PerlerCommandCenter.post(.exportPDF)
        spin(1.5)
        let sheet = s.window.attachedSheet
        out["windows_before"] = windowsBefore
        out["windows_after"] = NSApp.windows.map { $0.className }
        out["dialog_opened"] = (sheet != nil || NSApp.modalWindow != nil)
        out["sheet_class"] = sheet.map { String(describing: type(of: $0)) } ?? "nil"
        out["modal_window_class"] = NSApp.modalWindow.map { String(describing: type(of: $0)) } ?? "nil"
        // 合成 ESC（keyCode 53）发到 sheet/window
        if let target = sheet ?? NSApp.modalWindow ?? (s.window.isKeyWindow ? s.window : nil) {
            s.eventNumber += 1
            if let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: target.windowNumber, context: nil,
                                         characters: String(UnicodeScalar(27)),
                                         charactersIgnoringModifiers: String(UnicodeScalar(27)),
                                         isARepeat: false, keyCode: 53) {
                NSApp.postEvent(ev, atStart: false)
            }
            spin(1.5)
            out["closed_after_esc_event"] = (s.window.attachedSheet == nil && NSApp.modalWindow == nil)
            if !(out["closed_after_esc_event"] as? Bool ?? false) {
                NSApp.sendAction(#selector(NSResponder.cancelOperation(_:)), to: nil, from: nil)
                spin(1.2)
                out["closed_after_cancelOperation"] = (s.window.attachedSheet == nil && NSApp.modalWindow == nil)
            }
        }
        return out
    }
}
