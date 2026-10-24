# T19 快捷键真绑定 · E2E keytest 证据（qa/ui/keyboard/）

> 现象（用户实测）：界面到处写着 ⌘O/⌘E/⌘G/⌘./ESC/空格，但**快捷键都没有绑定**。
> 根因（Lead 审计 + 本任务复核）：
> 1) 只有「生成图纸」按钮上有 `.keyboardShortcut("g")`，且无图时按钮 disabled → ⌘G 实际无效；
> 2) ⌘=/⌘-/⌘0 只挂在隐藏的 shortcutHost 上，缺少用户可感知入口；
> 3) ⌘O、⌘E、⇧⌘E、⌘.、ESC 关闭画廊、空格按住对比 全部未绑定——纯“假提示”。

## 实现

| 文件 | 内容 |
|---|---|
| app/Sources/PerlerApp/KeyboardCommands.swift（新增） | `AppCommand`（8 项）、`AppShortcuts` 单一来源快捷键表（⌘O/⌘G/⌘./⌘E/⇧⌘E/⌘=/⌘-/⌘0）、`Notification.Name.perlerCommand` + post/userInfo、`KeyboardCommands: Commands`（File 菜单，保留 Edit/View 标准菜单）、`SpaceCompareGate` 纯函数、`KeyStateCatcher`（NSEvent 本地 keyDown/keyUp 处理空格，跳过文本输入态/弹窗态；并拦截 ⇧⌘E 避免 AppKit 将其误匹配同 key 的 ⌘E） |
| app/Sources/PerlerApp/PerlerApp.swift | `.commands { KeyboardCommands() }`；新增仅 `PERLER_KEYTEST=1` 生效的 E2E 钩子：dump 菜单快捷键 → post 8 个合成键事件（正确 windowNumber/keyCode/modifiers）→ 打印 `[KEYTEST] done` 后退出 |
| app/Sources/PerlerApp/ContentView.swift | 删除 generateButton 的 `.keyboardShortcut("g")` 与隐藏 shortcutHost；`.onReceive(.perlerCommand)` 统一分发（open/generate/cancel/exportPNG/exportPDF/zoomIn/zoomOut/resetView），无图/未生成/非忙时给状态栏提示；空格 KeyStateCatcher 驱动 `compareOriginal`；画廊两个关闭按钮加 `.keyboardShortcut(.cancelAction)`；提示文案改为「按住空格 / 按钮」 |
| app/Tests/PerlerAppTests/ShortcutTests.swift（新增） | 6 项：命令覆盖/快捷键表完整性/期望映射（含 ⇧⌘E）/通知映射/空格 gate（文本态/弹窗态/无图/带修饰键）/菜单标题与展示 |

## E2E keytest（真实启动 app + 合成键盘事件）

运行：`PERLER_KEYTEST=1 app/.build/debug/PerlerApp > qa/ui/keyboard/keytest.log 2>&1`

结果（详见 keytest.log）：
- `[KEYTEST] menu File > ...` 8 项全部存在且快捷键正确：打开图片 ⌘O、生成图纸 ⌘G、取消生成 ⌘.、导出 PNG ⌘E、导出 PDF ⇧⌘E、放大 ⌘=、缩小 ⌘-、重置视图 ⌘0
- `[KEYTEST] post` **9** 条 → `[KEYTEST] action=` **9** 条：8 个菜单命令 + 追加「⇧⌘=（⌘+）→ zoomIn」可达性用例，逐项对应 openImage / generate / exportPNG / exportPDF / zoomIn / zoomOut / resetView / cancelGenerate / zoomIn（zoomIn ×2）
- `[KEYTEST] assert actions=9/9 multiset=true`、`[KEYTEST] assert shiftEqualsZoomIn=true zoomInCount=2`（⇧⌘= 与 ⌘= 都真正生效）
- 无图/未生成时状态栏提示（keytest 日志 `[KEYTEST] hint=...`）：`请先导入图片或选择模板（⌘O）`、`还没有可导出的图纸，请先生成（⌘G）`、`当前没有正在进行的生成`
- `[KEYTEST] done` 1 条
- 8/8 action 一致后自动退出

## 其他验收

- ⌘= / ⌘+ 双入口：菜单 keyEquivalent 仍是 `=`（⌘=）；KeyStateCatcher 前置拦截 keyCode 24 + command+shift（用户按 ⌘+ 实际是 ⇧⌘=）派发 zoomIn 并消费；界面提示统一为「⌘= / ⌘+」，keytest 断言两者均生效。
- 空格按住对比：`SpaceCompareGate` 单测覆盖（keyCode 49、无 cmd/opt/ctrl、非文本输入、无弹窗、有图纸）；仅 UI 手动手感需人工走查（keytest 运行时处于封面态无图纸，不在 keytest 中伪造图表上下文）。
- ESC：特效画廊关闭按钮（header/footer）绑定 `.cancelAction`；PDF confirmationDialog 取消按钮为 `.cancel` 默认响应 ESC；色卡弹窗已有 cancelAction。
- 门禁：swift build 通过；swift test **117/117**（111 + ShortcutTests 6）。未 commit/push。