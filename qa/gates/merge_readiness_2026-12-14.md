# 2.6.1 并入 master 前检查报告（2026-12-14）

> 结论：本地 4 套门禁 500/0 全绿；发现并修复 3 个会阻断合并/CI 的问题（见 §3）。
> 仓库没有 `main` 分支，默认分支为 `master`（`origin/HEAD -> origin/master`），本报告按并入 `master` 检查。

## 1. 分支状态与合并可行性

| 项 | 值 |
|---|---|
| 默认分支 | `master`（无 `main`），未设置保护 |
| 远端 master | `ed832e3` |
| 远端 dev-2.0（检查前） | `1c87882`（2.6.1 三个提交尚未推送） |
| origin/master...dev-2.0 | **0 behind / 62 ahead**（含本报告提交）；可 fast-forward，无合并冲突 |
| origin/dev-2.0...dev-2.0 | **0 behind / 6 ahead**（2.6.1 三个 + 本次修复两个 + 本报告） |
| 其他分支 | `origin/ui更改版__安卓andwin` 为 2026-03 的旧分支（12 个独有提交，未合入），与本次无关 |
| 打开中的 PR / Issue | 0 / 0 |

本地 `master`（`eb887b1`）是 `dev-2.0` 的祖先，合并同样是 fast-forward。

本次新增提交：
- `f450e44` fix(deps): requirements 中 opencv-python 版本号修正
- `5cbd859` ci: swift-tests 工作目录 + 统一安装 requirements
- 本报告（docs(qa)）

## 2. 本地门禁复测（2026-12-14，严格顺序执行）

| 套件 | 结果 | 说明 |
|---|---|---|
| `tests/run_tests.py` | **279 通过 / 0 失败** | `conda run -n pindou`；另在仅装 `requirements.txt` 的干净 venv 复跑 279/0 |
| `tests/gui_smoke.py` | **92 通过 / 0 失败** | 零弹窗零交互 |
| `tests/stress_protocol.py` | **12 通过 / 0 失败** | 取消风暴/垃圾输入/内存基线 |
| `cd app && swift test` | **117 通过 / 0 失败** | 用干净 venv 的 Python 作为 `PERLER_PYTHON` 模拟 CI 环境复跑仍 117/0 |
| **合计** | **500 / 0** | 与 README 基线一致 |

环境注记（本机 DSH 沙箱，不是仓库问题）：`swift test` 在沙箱内需加 `--disable-sandbox`，并为
`CLANG_MODULE_CACHE_PATH` / `SWIFTPM_MODULECACHE_OVERRIDE` 指定可写目录（否则 clang module cache 写入被拒）；
同时注入 `PERLER_*` 临时目录做数据隔离。普通终端/CI 直接 `cd app && swift test` 即可。
测试运行后 `git status` 无跟踪文件变化（测试隔离有效）。

## 3. 发现并修复的阻断项

### 3.1 requirements.txt 的 opencv-python 版本不存在

- 原内容 `opencv-python==4.14.0` 在 PyPI 上不存在（只有 `4.14.0.94` 等）；`pip install -r requirements.txt`
  直接报 `No matching distribution found for opencv-python==4.14.0`，README 的环境准备流程不可用。
- 环境实测已安装版本为 `4.14.0.94`（`pip show opencv-python`）。
- 修复：`requirements.txt` 改为 `opencv-python==4.14.0.94`。已用干净 venv 执行 `pip install -r requirements.txt`
  并复跑 `run_tests` → 279/0。

### 3.2 CI 历史全红；python-tests 缺 OpenCV 必失败（macOS/Windows 都受影响）

- GitHub Actions 共 5 次运行（均 `dev-2.0`），workflow 结论全部 `failure`；最近一次
  run `39718880404`（2026-10-22，`1c87882`）5 个 job 全部失败。job 日志需仓库管理员权限，匿名 API 仅能取到
  job/step 级结论。
- 在干净 venv（Pillow 13.0.0 / numpy 2.4.6，无 cv2）复现 `run_tests`：**275 通过 / 3 失败**：
  1. 线稿描边线条连续（≥2 邻居占比 ≥ 35%）：ge2=0.120
  2. 背景去除保留内部白色主体（不误删）：total=1200 white=0
  3. 背景去除对未触边背景色给出 warning
- 根因：CI 原配置故意不装 OpenCV，但 `run_tests` 的线稿描边/背景去除质量断言依赖 OpenCV；
  `ci.yml` 顶部注释「opencv 不装也照常通过」与测试事实不符。
- 修复：CI 各 job 统一 `pip install -r requirements.txt`（含 opencv-python）。修复后干净 venv
  `pip install -r requirements.txt` + `run_tests` → 279/0。

### 3.3 CI swift-tests 在仓库根运行 swift test，找不到 Package.swift

- 仓库根没有 `Package.swift`，Swift 包在 `app/`；原 `swift-tests` job 直接 `run: swift test`，
  必然失败（与历史 5 次失败中 swift-tests 均失败吻合）。
- 修复：给该 step 增加 `working-directory: app`。已用干净 venv Python 作为 `PERLER_PYTHON`
  模拟 CI 环境：117/0。

## 4. 合并步骤（所有者执行；本次未 push、未合并）

```bash
# 1) 推送分支（含 2.6.1 三个提交 + 本次两个修复 + 本报告）
git push origin dev-2.0

# 2) 方式 A：GitHub 上开 PR dev-2.0 -> master，等 CI 绿后合并
#    方式 B：本地 fast-forward（master 为 dev-2.0 祖先）
git checkout master && git merge --ff-only dev-2.0 && git push origin master
```

合并前建议在 Actions 页面确认最新的 python-tests（macOS/Windows）与 swift-tests 为绿。

## 5. 仍需所有者决策 / 剩余风险（非本次阻塞）

- **公开仓库的素材授权**：`docs/ARCHITECTURE.md` 已注明开始页 hero 照片为本地示例素材，
  “公开发布/上架前应替换为明确授权的照片”；仓库为 public，合并到 master 前请确认是否接受/替换。
- **Windows 侧无法本地验证**：python-tests Windows 与 gui-smoke-windows 的首次绿需推送后观察；
  `gui-smoke-windows` 历史上一直失败且为 `continue-on-error: true` 观察项。
- **UI 测试观察项**：`ui-tests-macos` 在旧运行中曾成功、最近一次失败，属观察项（`continue-on-error`）。
- **仓库无 LICENSE 文件**（公开仓库，如有分发/授权打算建议补）。
- **文档漂移（低风险，未改）**：`docs/ARCHITECTURE.md` 头部“最后更新 2026-10-21（2.5.0）”与已含 2.6.0/2.6.1 章节不符；
  `qa/gates/final_report.md` 中“2.6.1 改动未提交、HEAD 仍为 1c87882”已被后续提交取代；README 的 XCUITest 说明与历史 CI 成功记录略有出入。
- README 当前测试基线（279/92/12/117，共 500）与本次复测一致，无需更新数字。
