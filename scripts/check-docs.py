#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""检查 Markdown 中的相对链接是否存在。"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".git", ".build", "build", ".swiftpm"}
LINK_PATTERN = re.compile(r"\[[^\]]*\]\(([^)]+)\)")


def main() -> int:
    missing: list[str] = []
    for path in ROOT.rglob("*.md"):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        text = path.read_text(encoding="utf-8")
        for match in LINK_PATTERN.finditer(text):
            target = match.group(1).split("#", 1)[0].strip()
            if not target or "://" in target or target.startswith("mailto:"):
                continue
            target = unquote(target.strip("<>"))
            if target.startswith("/"):
                resolved = ROOT / target.lstrip("/")
            else:
                resolved = (path.parent / target).resolve()
            if not resolved.exists():
                missing.append(f"{path.relative_to(ROOT)} -> {target}")

    if missing:
        print("发现失效链接：", file=sys.stderr)
        for item in missing:
            print(f"  {item}", file=sys.stderr)
        return 1

    print("文档链接检查通过。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
