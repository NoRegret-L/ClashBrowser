#!/usr/bin/env python3
"""Set the HarmonyOS application, launcher and splash icon resource indices."""
from __future__ import annotations

import re
import sys
from pathlib import Path


def object_end(text: str, start: int) -> int:
    depth = 0
    quote: str | None = None
    escaped = False
    line_comment = False
    block_comment = False
    i = start
    while i < len(text):
        ch = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if line_comment:
            if ch == "\n":
                line_comment = False
        elif block_comment:
            if ch == "*" and nxt == "/":
                block_comment = False
                i += 1
        elif quote:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == quote:
                quote = None
        elif ch == "/" and nxt == "/":
            line_comment = True
            i += 1
        elif ch == "/" and nxt == "*":
            block_comment = True
            i += 1
        elif ch in ("'", '"'):
            quote = ch
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    raise ValueError("Unclosed JSON5 object")


def find_object(text: str, anchor: str, *, after_array: bool = False) -> tuple[int, int]:
    match = re.search(anchor, text)
    if not match:
        raise ValueError(f"Missing JSON5 anchor: {anchor}")
    start = text.find("{", match.end() if after_array else match.start(), len(text))
    if start < 0:
        raise ValueError(f"Missing object after: {anchor}")
    return start, object_end(text, start)


def set_field(text: str, start: int, end: int, key: str, value: str) -> str:
    body = text[start:end + 1]
    pattern = re.compile(
        rf'(?m)^([ \t]*)(["\']?{re.escape(key)}["\']?)\s*:\s*[^,\n]*(?:,)?[ \t]*$'
    )
    match = pattern.search(body)
    replacement = f'"{key}": "{value}",'
    if match:
        line_start = body.rfind("\n", 0, match.start()) + 1
        line_end = body.find("\n", match.end())
        if line_end < 0:
            line_end = len(body)
        indent = match.group(1)
        body = body[:line_start] + indent + replacement + body[line_end:]
    else:
        body = body[:1] + "\n      " + replacement + body[1:]
    return text[:start] + body + text[end + 1:]


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("usage: configure-ohos-branding.py APP_JSON5 MODULE_JSON5")
    app_path, module_path = map(Path, sys.argv[1:])
    app = app_path.read_text(encoding="utf-8")
    start, end = find_object(app, r'"app"\s*:\s*\{')
    app = set_field(app, start, end, "icon", "$media:app_icon")
    app_path.write_text(app, encoding="utf-8")

    module = module_path.read_text(encoding="utf-8")
    start, end = find_object(module, r'"abilities"\s*:\s*\[', after_array=True)
    module = set_field(module, start, end, "icon", "$media:icon")
    start, end = find_object(module, r'"abilities"\s*:\s*\[', after_array=True)
    module = set_field(module, start, end, "startWindowIcon", "$media:icon_startwindow")
    module_path.write_text(module, encoding="utf-8")

    assert '"icon": "$media:app_icon"' in app
    assert '"icon": "$media:icon"' in module
    assert '"startWindowIcon": "$media:icon_startwindow"' in module
    print("HarmonyOS app, launcher and splash icon references verified")


if __name__ == "__main__":
    main()
