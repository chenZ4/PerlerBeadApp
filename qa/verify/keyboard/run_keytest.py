#!/usr/bin/env python3
"""T20 独立 E2E：自己启动真实 app（PERLER_KEYTEST=1）抓 stdout，断言菜单快捷键/8 个 action/done。
不读取实现方日志；两次独立运行 + 一次无 env 负对照。仅写 qa/verify/。
用法: python3 qa/verify/keyboard/run_keytest.py
"""
import json
import os
import subprocess
import sys
import time

NL = chr(10)
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
BIN = os.path.join(ROOT, "app/.build/debug/PerlerApp")
OUT = os.path.join(ROOT, "qa/verify/evidence/keyboard")
os.makedirs(OUT, exist_ok=True)

MENU_EXPECTED = [
    ("打开图片…", "o", "cmd+"),
    ("生成图纸", "g", "cmd+"),
    ("取消生成", ".", "cmd+"),
    ("导出 PNG…", "e", "cmd+"),
    ("导出 PDF…", "e", "shift+cmd+"),
    ("放大", "=", "cmd+"),
    ("缩小", "-", "cmd+"),
    ("实际大小 / 重置视图", "0", "cmd+"),
]
# 最终实现：8 个菜单命令 + 1 个 ⇧⌘= 边角场景（KeyStateCatcher 拦截后也派发 zoomIn）
ACTION_MULTISET = ["openImage", "generate", "exportPNG", "exportPDF",
                   "zoomIn", "zoomOut", "resetView", "cancelGenerate", "zoomIn"]
ACTION_UNIQUE = ["openImage", "generate", "exportPNG", "exportPDF",
                 "zoomIn", "zoomOut", "resetView", "cancelGenerate"]
HINT_MARKERS = ["请先导入图片", "还没有可导出的图纸", "当前没有正在进行的生成"]


def base_env():
    env = dict(os.environ)
    env["PERLER_APPEARANCE"] = "light"
    env["PERLER_WINDOW_SIZE"] = "1280x800"
    return env


def write_log(tag, lines):
    log = os.path.join(OUT, tag + ".log")
    with open(log, "w", encoding="utf-8") as f:
        f.write(NL.join(lines) + NL)
    return log


def launch(tag, timeout=30.0):
    env = base_env()
    env["PERLER_KEYTEST"] = "1"
    proc = subprocess.Popen([BIN], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, env=env, cwd=ROOT)
    lines = []
    deadline = time.time() + timeout
    try:
        while time.time() < deadline:
            line = proc.stdout.readline()
            if line == "":
                if proc.poll() is not None:
                    break
                continue
            lines.append(line.rstrip(NL))
            if "[KEYTEST] done" in line:
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                break
        else:
            proc.terminate()
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
    return lines, write_log(tag, lines)


def launch_negative(tag="keytest_noenv", wait=3.5):
    env = base_env()
    env.pop("PERLER_KEYTEST", None)
    proc = subprocess.Popen([BIN], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, env=env, cwd=ROOT)
    time.sleep(wait)
    if proc.poll() is None:
        proc.terminate()
    try:
        out, _ = proc.communicate(timeout=8)
    except subprocess.TimeoutExpired:
        proc.kill()
        out, _ = proc.communicate()
    lines = (out or "").splitlines()
    return lines, write_log(tag, lines)


def parse_menu(lines):
    items = []
    prefix = "[KEYTEST] menu "
    for ln in lines:
        if not ln.startswith(prefix):
            continue
        rest = ln[len(prefix):]
        try:
            _, title_key = rest.split(" > ", 1)
            title, key_part = title_key.rsplit(" key=", 1)
            key, mods = key_part.rsplit(" mods=", 1)
        except ValueError:
            continue
        items.append((title, key, mods))
    return items


def parse_actions(lines):
    return [ln.split("action=", 1)[1].strip() for ln in lines
            if ln.startswith("[KEYTEST] action=")]


def run_checks(tag):
    lines, log = launch(tag)
    menu = parse_menu(lines)
    actions = parse_actions(lines)
    res = {"tag": tag, "log": log, "menu": menu, "actions": actions,
           "done": any("[KEYTEST] done" in ln for ln in lines),
           "hints": [ln.split("[KEYTEST] hint=", 1)[1] for ln in lines
                     if ln.startswith("[KEYTEST] hint=")]}
    file_menu = [e for e in MENU_EXPECTED if (e[0], e[1], e[2]) in menu]
    res["menu_expected_missing"] = [list(e) for e in MENU_EXPECTED
                                    if (e[0], e[1], e[2]) not in menu]
    res["menu_expected_ok"] = len(res["menu_expected_missing"]) == 0
    combos = [(k, m) for (t, k, m) in file_menu]
    res["duplicate_combos"] = sorted({c for c in combos if combos.count(c) > 1})
    unique_found = [a for a in ACTION_UNIQUE if a in actions]
    res["actions_expected_missing"] = [a for a in ACTION_UNIQUE if a not in actions]
    res["actions_extra"] = [a for a in actions if a not in ACTION_UNIQUE + ["zoomIn"]]
    res["actions_ok"] = (len(res["actions_expected_missing"]) == 0
                         and len(res["actions_extra"]) == 0
                         and sorted(actions) == sorted(ACTION_MULTISET))
    res["zoomIn_count"] = actions.count("zoomIn")
    res["assert_lines"] = [ln for ln in lines if "[KEYTEST] assert" in ln]
    res["assert_ok"] = any("multiset=true" in ln for ln in res["assert_lines"])         and any("shiftEqualsZoomIn=true" in ln for ln in res["assert_lines"])
    res["hints_ok"] = all(any(m in h for h in res["hints"]) for m in HINT_MARKERS)
    res["pass"] = (res["menu_expected_ok"] and res["actions_ok"] and res["done"]
                   and not res["duplicate_combos"] and res["hints_ok"]
                   and res["assert_ok"])
    return res


def main():
    if not os.path.exists(BIN):
        print("BIN missing:", BIN)
        return 2
    results = [run_checks("keytest_run1"), run_checks("keytest_run2")]
    stable = (results[0]["actions"] == results[1]["actions"]
              and set(results[0]["menu"]) == set(results[1]["menu"]))
    neg_lines, neg_log = launch_negative()
    neg_keytest = [ln for ln in neg_lines if "[KEYTEST]" in ln]
    summary = {"runs": results, "stable_across_runs": stable,
               "noenv_log": neg_log, "noenv_keytest_lines": neg_keytest,
               "noenv_ok": len(neg_keytest) == 0,
               "all_pass": all(r["pass"] for r in results) and stable
                           and len(neg_keytest) == 0}
    out = os.path.join(OUT, "keytest_summary.json")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=2)
    for r in results:
        print("===", r["tag"], "PASS" if r["pass"] else "FAIL",
              "| menu_ok", r["menu_expected_ok"],
              "| actions", len(r["actions"]),
              "| done", r["done"], "| hints_ok", r["hints_ok"],
              "| dup", r["duplicate_combos"],
              "| missing", r["menu_expected_missing"],
              "| extra", r["actions_extra"])
        print("    actions:", r["actions"])
        print("    hints:", r["hints"])
    print("stable_across_runs:", stable, "| noenv_ok:", len(neg_keytest) == 0)
    print("summary ->", out)
    return 0 if summary["all_pass"] else 1


if __name__ == "__main__":
    sys.exit(main())
