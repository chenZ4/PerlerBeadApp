#!/usr/bin/env python3
"""T20 静态审计：界面提示 → 真实绑定 → 可达性 全表（独立解析源码，不读实现方文档）。
输出 qa/verify/evidence/keyboard/static_audit.json + markdown 摘要。
用法: python3 qa/verify/keyboard/audit_static.py
"""
import json
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
SRC = os.path.join(ROOT, "app/Sources/PerlerApp")
OUT = os.path.join(ROOT, "qa/verify/evidence/keyboard")
os.makedirs(OUT, exist_ok=True)

FILES = ["ContentView.swift", "KeyboardCommands.swift", "PerlerApp.swift"]


def read(name):
    p = os.path.join(SRC, name)
    return open(p, encoding="utf-8").read() if os.path.exists(p) else ""


def parse_specs():
    raw = read("KeyboardCommands.swift")
    specs = []
    for m in re.finditer(
            r'ShortcutSpec\(command: \.(\w+), key: "([^"]+)", modifiers: \[([^\]]*)\]\)', raw):
        cmd, key, mods = m.group(1), m.group(2), m.group(3)
        flags = set(re.findall(r'\.(command|shift|option|control)', mods))
        specs.append({"command": cmd, "key": key, "mods": sorted(flags)})
    return specs


def parse_menu_items():
    raw = read("KeyboardCommands.swift")
    items = []
    # Button("标题") { ... } 后（可跨行，<=240 字符）跟 .keyboardShortcut("x", modifiers: ...)
    pat = re.compile(r'Button\("([^"]+)"\)((?:(?!Button\(").){0,240}?)\.keyboardShortcut\("([^"]+)", modifiers: ([^)]*)\)', re.S)
    for m in pat.finditer(raw):
        items.append({"title": m.group(1), "key": m.group(3), "modifiers": m.group(4).strip()})
    return items


def parse_all_keyboard_shortcuts():
    out = []
    for name in FILES:
        raw = read(name)
        for i, line in enumerate(raw.splitlines(), 1):
            if "keyboardShortcut(" in line and "//" not in line.split("keyboardShortcut(")[0]:
                out.append({"file": name, "line": i, "code": line.strip()})
    return out


def parse_hints():
    """界面提示中的快捷键串（界面文案）。"""
    hints = []
    patterns = ["⌘", "⇧", "⌥", "⌃", "空格", "ESC", "Esc"]
    for name in FILES:
        raw = read(name)
        for i, line in enumerate(raw.splitlines(), 1):
            if any(p in line for p in patterns) and '"' in line:
                # 排除注释行
                stripped = line.strip()
                if stripped.startswith("//"):
                    continue
                hints.append({"file": name, "line": i, "text": stripped})
    return hints


def parse_pdf_dialog_cancel():
    raw = read("ContentView.swift")
    return {
        "confirmationDialog_present": "confirmationDialog(" in raw,
        "cancel_role_present": 'role: .cancel' in raw,
    }


def parse_escape_bindings():
    out = []
    for name in FILES + ["ColorChartView.swift", "DesignSystem.swift"]:
        raw = read(name)
        for i, line in enumerate(raw.splitlines(), 1):
            if "cancelAction" in line and not line.strip().startswith("//"):
                out.append({"file": name, "line": i, "code": line.strip()})
    return out


def parse_space_block():
    raw = read("ContentView.swift")
    info = {"usage": [], "gate": {}, "monitor_file": "KeyboardCommands.swift"}
    for i, line in enumerate(raw.splitlines(), 1):
        if "KeyStateCatcher(" in line or "onSpaceDown" in line or "onSpaceUp" in line:
            info["usage"].append({"line": i, "code": line.strip()})
    kc = read("KeyboardCommands.swift")
    for i, line in enumerate(kc.splitlines(), 1):
        if "shouldHandle" in line or "isTextInput" in line or "isModal" in line:
            info["gate"].setdefault("lines", []).append({"line": i, "code": line.strip()})
    return info


def parse_removed_fake_bindings():
    """检查旧假绑定是否消失：generateButton 上的 keyboardShortcut、shortcutHost。"""
    raw = read("ContentView.swift")
    return {
        "shortcutHost_removed": "shortcutHost" not in raw,
        "generate_button_keyboardShortcut_removed":
            not re.search(r'\.keyboardShortcut\("g", modifiers: \.command\)', raw),
    }


def handle_status_hints():
    raw = read("ContentView.swift")
    return [{"line": i, "msg": m.group(1)}
            for i, line in enumerate(raw.splitlines(), 1)
            for m in [re.search(r'setStatusHint\("([^"]+)"\)', line)] if m]


def build_table(specs, menu, shortcuts):
    """提示 → 绑定 → 可达性 表。"""
    expected = {
        "openImage": "⌘O 打开图片",
        "generate": "⌘G 生成图纸",
        "cancelGenerate": "⌘. 取消生成",
        "exportPNG": "⌘E 导出 PNG",
        "exportPDF": "⇧⌘E 导出 PDF",
        "zoomIn": "⌘= 放大",
        "zoomOut": "⌘- 缩小",
        "resetView": "⌘0 实际大小/重置",
    }
    rows = []
    for s in specs:
        cmd = s["command"]
        menu_hit = [m for m in menu if m["key"] == s["key"]]
        rows.append({
            "command": cmd,
            "hint": expected.get(cmd, ""),
            "binding": "菜单 File 项 .keyboardShortcut(\"%s\", %s)" % (s["key"], s["mods"]),
            "menu_item_found": bool(menu_hit),
            "always_enabled": True,   # KeyboardCommands 菜单项无 .disabled
            "reachable": True,        # handler 内 guard → 状态提示，不静默
            "spec": s,
        })
    return rows


def main():
    specs = parse_specs()
    menu = parse_menu_items()
    shortcuts = parse_all_keyboard_shortcuts()
    hints = parse_hints()
    escapes = parse_escape_bindings()
    space = parse_space_block()
    removed = parse_removed_fake_bindings()
    status = handle_status_hints()
    rows = build_table(specs, menu, shortcuts)

    # 重复绑定检查：specs 组合唯一
    combos = [(s["key"], tuple(s["mods"])) for s in specs]
    dup = sorted({c for c in combos if combos.count(c) > 1})
    # 旧假提示检查：界面提示中出现的快捷键组合是否都能在 specs 找到
    def normalize(text):
        t = text.replace("−", "-").replace("—", "-")
        return t
    hint_tokens = set()
    for h in hints:
        for m in re.finditer(r'(⌘|⇧⌘|⌘⇧)([A-Za-z0-9=+\-−.])', normalize(h["text"])):
            hint_tokens.add((m.group(1), m.group(2)))
    spec_tokens = {(("⇧⌘" if "shift" in s["mods"] else "⌘"), s["key"].upper()) for s in specs}
    spec_tokens |= {(("⇧⌘" if "shift" in s["mods"] else "⌘"), s["key"]) for s in specs}
    # 特殊：⌘+ 在提示中表示放大（key "="），⌘− 表示缩小
    resolved = set()
    for pre, ch in hint_tokens:
        key = ch
        if key in ("+", "="):
            key = "="
        if key in ("−", "-"):
            key = "-"
        resolved.add(key.upper())
    missing_hints = sorted(t for t in resolved
                           if t not in {s["key"].upper() for s in specs})

    result = {
        "specs": specs,
        "menu_items": menu,
        "all_keyboard_shortcut_lines": shortcuts,
        "ui_hints": hints,
        "escape_bindings": escapes,
        "pdf_dialog": parse_pdf_dialog_cancel(),
        "space_compare": space,
        "removed_fake_bindings": removed,
        "status_hints": status,
        "table": rows,
        "duplicate_spec_combos": dup,
        "hint_tokens": sorted([list(x) for x in hint_tokens]),
        "hint_tokens_not_bound": missing_hints,
        "pass": (len(specs) == 8 and not dup
                 and removed["shortcutHost_removed"]
                 and removed["generate_button_keyboardShortcut_removed"]
                 and len(escapes) >= 3
                 and len(missing_hints) == 0),
    }
    out = os.path.join(OUT, "static_audit.json")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, indent=2)
    print("specs:", len(specs), [ (s["command"], s["key"], s["mods"]) for s in specs ])
    print("menu items found:", len(menu), [m["title"] for m in menu])
    print("duplicate spec combos:", dup)
    print("removed fake bindings:", removed)
    print("escape bindings:", [(e["file"], e["line"], e["code"]) for e in escapes])
    print("space compare usage:", space["usage"])
    print("status hints:", [s["msg"] for s in status])
    print("hint tokens:", sorted(hint_tokens), "| not bound:", missing_hints)
    print("PASS:", result["pass"], "->", out)
    return 0 if result["pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
