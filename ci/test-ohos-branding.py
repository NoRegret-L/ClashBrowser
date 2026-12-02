#!/usr/bin/env python3
"""Regression tests for HarmonyOS app and launcher icon configuration."""
from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIGURE = ROOT / "ci" / "configure-ohos-branding.py"


def main() -> None:
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary)
        app = root / "app.json5"
        module = root / "module.json5"
        app.write_text(
            '{\n  "app": {\n    "bundleName": "io.example.test",\n'
            '    "icon": "$media:old_app_icon",\n  }\n}\n',
            encoding="utf-8",
        )
        module.write_text(
            '{\n  "module": {\n    "abilities": [{\n'
            '      "name": "EntryAbility",\n'
            '      "icon": "$media:old_entry_icon",\n'
            '      "skills": [],\n'
            '    }],\n  }\n}\n',
            encoding="utf-8",
        )
        for _ in range(2):
            subprocess.run(
                [sys.executable, str(CONFIGURE), str(app), str(module)],
                check=True,
                capture_output=True,
                text=True,
            )
        app_text = app.read_text(encoding="utf-8")
        module_text = module.read_text(encoding="utf-8")
        assert app_text.count('"icon": "$media:app_icon"') == 1
        assert module_text.count('"icon": "$media:icon"') == 1
        assert module_text.count('"startWindowIcon": "$media:icon_startwindow"') == 1
        assert "$media:old_app_icon" not in app_text
        assert "$media:old_entry_icon" not in module_text
    print("HarmonyOS branding configuration tests passed")


if __name__ == "__main__":
    main()
