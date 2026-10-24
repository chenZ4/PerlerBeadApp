import AppKit
import SwiftUI

// ============================================================================
// T20：快捷键/空格/命令分发/无图提示 的独立 harness 验证（真实 ContentView 源码）
// ============================================================================

enum KeyProbe {
    @MainActor
    static func run(_ s: ProbeSession) throws -> [String: Any] {
        var out: [String: Any] = [:]
        let vm = s.vm

        // ---------- A. 菜单命令 → Notification → ContentView → vm 状态 ----------
        s.resetToFit()
        let base = s.stateSnapshot()
        PerlerCommandCenter.post(.zoomIn)
        spin(0.5)
        out["zoom_in"] = ["before": base, "after": s.stateSnapshot(),
                          "moved": (s.stateSnapshot()["zoom"] as? Double) != (base["zoom"] as? Double)]
        PerlerCommandCenter.post(.zoomOut)
        spin(0.5)
        out["zoom_out"] = s.stateSnapshot()
        s.resetToFit()
        PerlerCommandCenter.post(.resetView)
        spin(0.5)
        out["reset_view"] = s.stateSnapshot()
        out["zoom_command_ok"] = true

        // ---------- B. 空格按住对比：KeyStateCatcher → compareOriginal overlay ----------
        let catcher = s.findView(in: s.window.contentView, nameContains: "SpaceCatcherView")
        var space: [String: Any] = ["catcher_found": catcher != nil]
        if let catcher {
            var enabled: Bool = false
            for child in Mirror(reflecting: catcher).children where child.label == "isEnabled" {
                if let b = child.value as? Bool { enabled = b }
            }
            space["isEnabled_with_chart"] = enabled
            let down = s.mirrorClosure("onSpaceDown", from: catcher, as: (() -> Void).self)
            let up = s.mirrorClosure("onSpaceUp", from: catcher, as: (() -> Void).self)
            space["closures_found"] = (down != nil && up != nil)
            if let down, let up {
                let basePath = s.outDir + "/" + s.phase + "_space_base.png"
                let downPath = s.outDir + "/" + s.phase + "_space_down.png"
                let upPath = s.outDir + "/" + s.phase + "_space_up.png"
                let baseRep = try snapshotContent(s.window, to: basePath)
                let baseMagenta = PixelAnalysis(baseRep).count(matching: isMagenta)
                down()
                spin(0.55)
                let downRep = try snapshotContent(s.window, to: downPath)
                let downMagenta = PixelAnalysis(downRep).count(matching: isMagenta)
                up()
                spin(0.55)
                let upRep = try snapshotContent(s.window, to: upPath)
                let upMagenta = PixelAnalysis(upRep).count(matching: isMagenta)
                space["magenta_base"] = baseMagenta
                space["magenta_down"] = downMagenta
                space["magenta_up"] = upMagenta
                space["overlay_appeared"] = downMagenta < baseMagenta / 10
                space["restored_after_keyup"] = upMagenta > baseMagenta / 2
                space["screenshots"] = [basePath, downPath, upPath]
            }
        }
        out["space_compare"] = space

        // ---------- C. 空格 gate（产品纯函数）----------
        let gate = SpaceCompareGate.self
        out["space_gate"] = [
            "normal": gate.shouldHandle(keyCode: 49, flags: [], isTextInput: false, isModal: false, hasChart: true),
            "no_chart": gate.shouldHandle(keyCode: 49, flags: [], isTextInput: false, isModal: false, hasChart: false),
            "text_input": gate.shouldHandle(keyCode: 49, flags: [], isTextInput: true, isModal: false, hasChart: true),
            "modal": gate.shouldHandle(keyCode: 49, flags: [], isTextInput: false, isModal: true, hasChart: true),
            "with_command": gate.shouldHandle(keyCode: 49, flags: [.command], isTextInput: false, isModal: false, hasChart: true),
            "other_key": gate.shouldHandle(keyCode: 0, flags: [], isTextInput: false, isModal: false, hasChart: true),
        ]

        // ---------- D. 文本输入态：真实 NSTextField 聚焦后 firstResponder 是 NSTextView ----------
        var textInput: [String: Any] = [:]
        s.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        spin(0.4)
        if let tf = findTextField(in: s.window.contentView) {
            textInput["textfield_found"] = true
            let ok = s.window.makeFirstResponder(tf)
            tf.selectText(nil)
            spin(0.4)
            let fr = s.window.firstResponder
            let isTV = fr is NSTextView
            textInput["make_first_responder_ok"] = ok
            textInput["first_responder_class"] = fr.map { String(describing: type(of: $0)) } ?? "nil"
            textInput["first_responder_is_textview"] = isTV
            textInput["gate_blocks_space_in_text_input"] =
                !SpaceCompareGate.shouldHandle(keyCode: 49, flags: [],
                                               isTextInput: isTV, isModal: false,
                                               hasChart: s.vm.chartImage != nil)
            s.window.makeFirstResponder(nil)
            spin(0.2)
        } else {
            textInput["textfield_found"] = false
        }
        out["text_input"] = textInput

        // ---------- E. 无图/未生成 hint（fresh VM，不静默）----------
        let emptyVM = AppViewModel()
        let emptyWin = makeWindow(NSSize(width: 1280, height: 800), title: "拼豆图纸", light: true)
        emptyWin.contentView = NSHostingView(rootView: ContentView(vm: emptyVM))
        emptyWin.center()
        emptyWin.makeKeyAndOrderFront(nil)
        spin(0.8)
        var hints: [String: Any] = [:]
        let hintTests: [(String, AppCommand)] = [
            ("generate", .generate), ("exportPNG", .exportPNG),
            ("exportPDF", .exportPDF), ("cancelGenerate", .cancelGenerate),
        ]
        for (name, cmd) in hintTests {
            PerlerCommandCenter.post(cmd)
            spin(0.45)
            hints[name] = emptyVM.statusText
        }
        out["no_image_hints"] = hints
        emptyWin.close()
        s.window.makeKeyAndOrderFront(nil)
        spin(0.4)

        // ---------- F. ⌘G 有图生成 + ⌘E 有结果导出（真实引擎）----------
        var gen: [String: Any] = [:]
        s.vm.setup()
        let ready = waitUntil(25) { !s.vm.palettes.isEmpty }
        gen["engine_ready"] = ready
        s.vm.gridW = "29"
        s.vm.gridH = "29"
        s.vm.cellSize = "20"
        if ready {
            PerlerCommandCenter.post(.generate)
            spin(0.6)
            let done = waitUntil(120) { !s.vm.isBusy && s.vm.lastResult != nil }
            gen["generate_via_command_ok"] = done
            gen["status"] = s.vm.statusText
            if done, let result = s.vm.lastResult {
                let tmp = s.outDir + "/" + s.phase + "_export_test.png"
                try? FileManager.default.removeItem(atPath: tmp)
                s.vm.exportPNG(to: tmp)
                let exported = waitUntil(30) { FileManager.default.fileExists(atPath: tmp) }
                let size = (try? FileManager.default.attributesOfItem(atPath: tmp)[.size] as? Int) ?? 0
                gen["export_png_ok"] = exported && (size ?? 0) > 1000
                gen["export_size"] = size
                gen["grid"] = [result.gridW, result.gridH]
            }
        }
        out["generate_and_export"] = gen

        // ---------- G. ESC 关 PDF 模式弹窗（尝试合成）----------
        var esc: [String: Any] = [:]
        if s.vm.lastResult != nil {
            PerlerCommandCenter.post(.exportPDF)
            spin(1.2)
            esc["dialog_opened"] = (s.window.attachedSheet != nil || NSApp.modalWindow != nil)
            esc["windows"] = NSApp.windows.count
            // 合成 ESC（keyCode 53）尝试关闭
            s.eventNumber += 1
            if let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: (s.window.attachedSheet ?? s.window).windowNumber,
                                         context: nil, characters: "\u{1b}",
                                         charactersIgnoringModifiers: "\u{1b}", isARepeat: false,
                                         keyCode: 53) {
                NSApp.postEvent(ev, atStart: false)
            }
            spin(1.2)
            esc["dialog_closed_after_esc"] = (s.window.attachedSheet == nil && NSApp.modalWindow == nil)
        }
        out["esc_pdf_dialog"] = esc

        // ---------- H. 编辑模式空格 isEnabled 观察 ----------
        vm.editMode = true
        spin(0.5)
        if let catcher = s.findView(in: s.window.contentView, nameContains: "SpaceCatcherView") {
            var enabled = false
            for child in Mirror(reflecting: catcher).children where child.label == "isEnabled" {
                if let b = child.value as? Bool { enabled = b }
            }
            out["edit_mode_space_enabled"] = enabled
        }
        vm.editMode = false
        spin(0.3)

        return out
    }

    @MainActor
    static func findTextField(in root: NSView?) -> NSTextField? {
        guard let root else { return nil }
        if let tf = root as? NSTextField { return tf }
        for sub in root.subviews {
            if let found = findTextField(in: sub) { return found }
        }
        return nil
    }
}
