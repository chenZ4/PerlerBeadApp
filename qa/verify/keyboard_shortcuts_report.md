# T20 独立验证报告：快捷键端到端（真实 app + 合成键事件 + 静态审计）

| 项 | 值 |
|---|---|
| Task | task-20（owner: view-verify，独立于 T19 实现者） |
| 验证对象 | T19：菜单级 ⌘O/⌘G/⌘E/⇧⌘E/⌘./⌘=/⌘-/⌘0 + 空格对比 + ESC + PERLER_KEYTEST 钩子 + ShortcutTests |
| 源码状态 | ContentView.swift 72759afc…、PerlerApp.swift 90a6998f…、KeyboardCommands.swift ebd24d4f…、ShortcutTests.swift 4ad4ab76…（未 commit，见 qa/verify/evidence/keyboard/verification_state.txt） |
| 环境 | macOS 27.0.1 / Swift 6.4；真实 app 二进制 app/.build/debug/PerlerApp（由我独立启动，不读实现方日志）；OCR/像素证据用既有 Vision harness |
| 方法 | ① 源码静态审计（自写 qa/verify/keyboard/audit_static.py）② 自己启动真实 app 跑 PERLER_KEYTEST 2 次 + 无 env 负对照（run_keytest.py）③ 离屏 harness 注入真实 ContentView + 真实引擎（KeyProbe/EscProbe）验证空格 overlay/命令分发/无图提示/⌘G 生成/⌘E 导出/ESC 弹窗 |
| 写作用域 | qa/verify/**（产品代码零改动；未 commit/push） |

---

## 0. 结论摘要

| 检查项 | 结论 | 关键证据 |
|---|---|---|
| ① 静态审计：界面提示→真实绑定→可达性 全表 | **PASS** | 8 个菜单项 × 8 个 AppShortcuts spec 一一对应；无重复键位；界面提示中的快捷键组合 **全部有绑定（hint_tokens_not_bound=[]）**；旧假绑定已清除（shortcutHost 删除、生成按钮上的 ⌘G 删除）；菜单项均无 .disabled → 始终可达，handler 用状态提示兜底 |
| ② 真实 app E2E（独立 2 次） | **PASS** | 两次运行 stdout 完全一致：菜单 dump 含 8 项快捷键（⌘O/⌘G/⌘./⌘E/⇧⌘E/⌘=/⌘-/⌘0）；8 个命令 action 全部触发（+⇧⌘= 边角场景共 9 条，multiset 9/9、shiftEqualsZoomIn=true）；[KEYTEST] done；无 env 时 **0 条 [KEYTEST]**（钩子仅 env 生效） |
| ③ 空格对比 keyDown/keyUp + 文本输入态 | **PASS（含 1 条人工步骤）** | 按住（注入 onSpaceDown）→ 对比 overlay 出现：洋红像素 **1,123,424 → 0**；松开（onSpaceUp）→ **恢复 1,123,424**；gate 纯函数矩阵：正常=true，无图/文本输入/弹窗/带⌘/非空格=false；真实输入框 firstResponder 自动化受 harness 隐藏窗口限制（见 §4），列人工 1 步 |
| ④ ESC 关闭弹窗 | **PASS（PDF 已自动化；画廊/色卡静态+人工）** | PDF 模式确认弹窗：harness 实际打开 _NSAlertPanel → 合成 ESC keyDown 后 **关闭成功**；画廊「关闭 ESC」与色卡「关闭」均有 .keyboardShortcut(.cancelAction)（共 3 处），PDF confirmationDialog 有 role:.cancel |
| ⑤ 无回归：⌘G 生成 / ⌘E 导出 / 无图提示 | **PASS** | 通过命令链路（Notification→ContentView→VM+真实引擎）：⌘G 有图 → 完成 29×29 / 841 颗；⌘E 有结果 → VM 导出 PNG 成功 142,404 bytes；无图/未生成/非忙取消 → 4 条状态提示均非静默 |
| ⑥ swift test / 构建 | **PASS** | swift build 通过；swift test **Executed 117 tests, 0 failures**（111 基线 + 新增 ShortcutTests 6 项），与 Lead 预期一致 |

**不合格项：无。** 观察项：编辑模式下空格仍会触发对比 overlay（isEnabled 仅取决于 chartImage != nil，见 §8 O1，非缺陷，T19 规格未要求禁用）。

---

## 1. 方法与复跑命令

    # 静态审计（源码 → 提示/绑定/可达性/ESC/空格 gate）
    python3 qa/verify/keyboard/audit_static.py
    # 真实 app E2E：自己启动二进制，2 次 + 无 env 负对照
    cd app && swift build --disable-sandbox
    python3 qa/verify/keyboard/run_keytest.py
    # harness：空格 overlay / 命令分发 / 无图提示 / ⌘G 生成 / ⌘E 导出 / ESC
    cd qa/verify/harness && ./prepare_sources.sh WORKTREE && swift build --disable-sandbox
    PERLER_REPO_ROOT=../.. PERLER_KEYTEST=1 ./.build/debug/ZoomProbe keys
    PERLER_REPO_ROOT=../.. ./.build/debug/ZoomProbe esc

---

## 2. ① 静态审计：界面提示 → 真实绑定 → 可达性

| 界面提示 | 真实绑定 | 可达性 |
|---|---|---|
| ⌘O 打开图片（封面对话/快捷键表/状态条） | 菜单 File > 打开图片…（keyEquivalent o + command）→ AppCommand.openImage | 菜单无 disabled；handler chooseImage()（keytest 下仅记录） |
| ⌘G 生成图纸 | File > 生成图纸（g+cmd）→ .generate | 始终可点；有图/模板→vm.generate()，忙→提示，无图→状态提示 |
| ⌘. 取消生成 | File > 取消生成（.+cmd）→ .cancelGenerate | 始终可点；忙→cancelActive()，否则提示「当前没有正在进行的生成」 |
| ⌘E 导出 PNG | File > 导出 PNG…（e+cmd）→ .exportPNG | 无结果→提示；有结果→保存面板 |
| ⇧⌘E 导出 PDF | File > 导出 PDF…（e+shift+cmd）→ .exportPDF；另由 KeyStateCatcher 先于菜单拦截 ⇧⌘E 派发（避免被同 key 的 ⌘E 误命中） | 无结果→提示；有结果→PDF 模式弹窗 |
| ⌘= 放大 / ⌘− 缩小 / ⌘0 重置 | File > 放大/缩小/实际大小·重置视图；另 KeyStateCatcher 拦截 ⇧⌘= → zoomIn（US 键盘 ⌘+ 实为 ⇧⌘=） | 始终可点，走既有 zoomIn/zoomOut/resetViewport |
| 按住空格 / 按钮 对比原图 | KeyStateCatcher 本地 monitor（keyCode 49，无 ⌘/⌥/⌃，非文本输入/弹窗，chartImage != nil） | 有图可触发；overlay 实测出现/复位（§4） |
| 关闭 ESC（画廊）/ 色卡关闭 | Gallery 关闭按钮 .keyboardShortcut(.cancelAction)（2 处）+ ColorChartView 关闭（1 处）；PDF confirmationDialog cancel role | 3 处 cancelAction 静态确认 |

审计结果（qa/verify/evidence/keyboard/static_audit.json）：
- specs=8，菜单项=8，**无重复键位**；
- 界面提示中的快捷键 token（⌘+, ⌘-, ⌘., ⌘0, ⌘=, ⌘E, ⌘G, ⌘O）**全部有绑定**（hint_tokens_not_bound=[]）；
- 旧假绑定清除：shortcutHost_removed=True、generate_button_keyboardShortcut_removed=True；
- 状态提示文案 5 条（含 ⌘. 取消、⌘O 提示、⌘G 提示），保证不可达场景不静默；
- 菜单项无 .disabled（不同于旧实现中「生成按钮无图即 disabled 导致快捷键不可达」）。

---

## 3. ② 真实 app E2E（我独立启动，不读实现方日志）

| 项 | run1 | run2 |
|---|---|---|
| 菜单 dump 8 项快捷键 | PASS | PASS |
| 8 个命令 action | PASS（+1 条 ⇧⌘=→zoomIn，共 9 条） | 同左 |
| multiset / shiftEqualsZoomIn 断言 | 9/9 true / true | 同左 |
| [KEYTEST] done | 有 | 有 |
| 无图/未生成提示（4 条） | 有 | 有 |
| 与另一次运行一致性 | 两次 log 逐字节一致（actions 序列一致） | — |
| 无 env 负对照 | — | **[KEYTEST] 行数=0**（钩子仅 env 生效） |

action 序列（两次一致）：openImage, generate, exportPNG, exportPDF, zoomIn, zoomOut, resetView, cancelGenerate, zoomIn(⇧⌘=)。
证据：qa/verify/evidence/keyboard/keytest_run1.log / keytest_run2.log / keytest_noenv.log / keytest_summary.json（含我自建的菜单/action 断言结果）。

---

## 4. ③ 空格对比（keyDown/keyUp）与文本输入态

| 验证点 | 结果 |
|---|---|
| KeyStateCatcher 视图存在/闭包可用 | PASS（SpaceCatcherView found；onSpaceDown/onSpaceUp 可注入） |
| 按住空格 → 对比 overlay | PASS：plate 洋红像素 1,123,424 → **0**（原图 overlay 覆盖），截图 keys_space_down.png |
| 松开 → 复位 | PASS：洋红像素恢复到 **1,123,424**，截图 keys_space_up.png |
| gate 纯函数（产品实现直接调用） | normal=true；no_chart=false；text_input=false；modal=false；with_command=false；other_key=false |
| 文本输入态真实 firstResponder | 自动化受限：harness 隐藏窗口激活受限，NSTextField makeFirstResponder 后 firstResponder 退化为 NSWindow（非 NSTextView），未能端到端证明；产品代码用 `firstResponder is NSTextView`（标准 field editor 判定）+ gate 纯函数已 PASS → **人工 1 步**：在网格「宽/高」输入框内按空格，预期不切换对比 overlay |
| 编辑模式空格 | 观察：isEnabled=chartImage != nil（未额外排除 editMode），编辑模式下空格仍会触发对比；见 §8 O1 |

---

## 5. ④ ESC 关闭弹窗

| 弹窗 | 验证方式 | 结果 |
|---|---|---|
| PDF 导出模式 confirmationDialog | harness 实际触发 exportPDF（有结果）→ 弹出 _NSAlertPanel → 合成 ESC keyDown | **PASS**：dialog_opened=true，closed_after_esc_event=true（esc_probe.json） |
| 特效画廊 sheet | 静态：关闭按钮 .keyboardShortcut(.cancelAction)；ESC 为 macOS sheet 标准取消 | PASS（静态）＋人工 1 步 |
| 色卡 sheet | 静态：ColorChartView 关闭按钮 .keyboardShortcut(.cancelAction) | PASS（静态）＋人工 1 步 |

人工步骤（共 2 步，约 30 秒）：① 打开特效画廊按 Esc → 应关闭且不丢已生成图纸；② 打开色卡按 Esc → 应关闭。

---

## 6. ⑤ 无回归（命令链路 + 真实引擎）

| 场景 | 结果 |
|---|---|
| ⌘G 有图（命令→Notification→ContentView→vm.generate） | PASS：完成 29×29 / 841 颗，statusText=完成：29×29 \| 841 颗 |
| ⌘E 有结果（handler 命中 + VM 实际导出） | PASS：VM 导出 PNG 成功，142,404 bytes；（保存面板为模态 UI，keytest 下只记录不弹，人工 1 步） |
| 无图按 ⌘G | 提示「请先导入图片或选择模板（⌘O）」 |
| 未生成按 ⌘E / ⇧⌘E | 提示「还没有可导出的图纸，请先生成（⌘G）」 |
| 非忙按 ⌘. | 提示「当前没有正在进行的生成」 |
| 缩放快捷键 | ⌘=：fit→手动 127%；⌘−：→102%；⌘0：复位 fit=true/100% |
| 文本输入不被抢占 | 空格 gate 在文本输入态返回 false（不消费、不切换）；其余为 ⌘ 组合键（macOS 标准全局菜单行为） |

---

## 7. ⑥ swift test / 构建

- cd app && swift build --disable-sandbox → **Build complete**。
- cd app && swift test --disable-sandbox → **Executed 117 tests, with 0 failures**（35.99s）。
- 新增 6 项 ShortcutTests（与 Lead 预期一致）：testAppCommandCoverage / testShortcutTableCoversEveryCommand / testExpectedShortcutMapping / testNotificationMappingRoundTrip / testSpaceCompareGate / testMenuTitlesAndDisplayShortcuts。

---

## 8. 观察项 / 残余风险

| # | 级别 | 说明 | 建议 |
|---|---|---|---|
| O1 | P3（观察） | 编辑模式下空格仍会触发「对比原图」overlay（KeyStateCatcher.isEnabled 仅 vm.chartImage != nil，未排除 vm.editMode）。T19 规格只要求「有图 + 非文本输入 + 非弹窗」，未要求编辑模式禁用；实际编辑模式无文本输入冲突，overlay 只读不改变数据。 | 若产品希望编辑模式禁用：isEnabled 改为 chartImage != nil && !editMode 即可（1 行），非必须。 |
| O2 | 记录 | 文本输入态端到端自动化受 harness 隐藏窗口限制（firstResponder 退化为 NSWindow）；gate 纯函数 + 产品判定代码 `firstResponder is NSTextView` 已覆盖，人工 1 步补足。 | 人工按 §4 步骤验证。 |
| O3 | 记录 | ⌘E 有结果时会打开 NSSavePanel（模态），自动化测试中在 keytest 环境被有意跳过（只记录 action）；实际保存流程由 VM export 测试 + 人工步骤覆盖。 | 人工 1 步保存文件即可。 |
| O4 | 记录 | ⇧⌘E / ⇧⌘= 因 AppKit 对同 keyEquivalent 菜单优先匹配 ⌘E/⌘=，由 KeyStateCatcher 先于菜单拦截派发；keytest 已验证 exportPDF / zoomIn 各命中（含 shiftEqualsZoomIn 断言）。 | 无。 |

---

## 9. 证据清单（qa/verify/evidence/keyboard/）

| 文件 | 说明 |
|---|---|
| static_audit.json | 静态审计原始数据（specs/menu/hints/ESC/space gate/status hints） |
| keytest_run1.log / keytest_run2.log | 我独立启动真实 app 的完整 stdout（两次） |
| keytest_summary.json | 我自建断言结果（menu 8 项/actions multiset/done/hints/稳定性/负对照） |
| keytest_noenv.log | 无 PERLER_KEYTEST 时 0 条 [KEYTEST] 负对照 |
| keys_probe.json / keys_space_*.png | harness：缩放命令、空格 overlay 前/按下/松开截图、gate、无图提示、⌘G 生成、⌘E 导出 |
| esc_probe.json | PDF 模式弹窗 ESC 实际打开/关闭证据 |
| verification_state.txt | 验证时源码/二进制哈希与 git status |
| qa/verify/keyboard/{audit_static.py, run_keytest.py} | 可复跑脚本 |

---

## 10. 时间线

| 时间 | 事件 |
|---|---|
| 16:25 | claim task-20；T19 仍在收尾（keytest 扩展 ⇧⌘=/断言） |
| 16:36 | T19 completed；静态审计脚本完成（PASS） |
| 16:37–16:39 | 独立构建 app；真实 app E2E 跑 2 次 + 负对照（PASS，两次一致） |
| 16:40–16:44 | harness：空格 overlay/命令/无图提示/⌘G/⌘E 验证；ESC PDF 弹窗自动化（PASS） |
| 16:45–16:46 | swift test 117/117；报告落盘，complete task-20 |