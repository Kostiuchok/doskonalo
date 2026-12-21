#!/usr/bin/env python3
"""Fails if a page reachable from www/index.html links to a missing local page."""
import re, sys
from pathlib import Path

WWW = Path(__file__).resolve().parent.parent / "www"
seen, queue, broken = set(), ["index.html"], []
while queue:
    page = queue.pop()
    if page in seen:
        continue
    seen.add(page)
    html = re.sub(r"<!--.*?-->", "", (WWW / page).read_text(encoding="utf-8"), flags=re.S)
    for target in re.findall(r"""(?:href|action)=["']([\w .-]+\.(?:html|php))(?:[?#][^"']*)?["']""", html):
        if not (WWW / target).is_file():
            broken.append(f"{page} -> {target}")
        elif target.endswith(".html"):
            queue.append(target)
print(f"checked {len(seen)} pages")
if broken:
    sys.exit("broken links:\n" + "\n".join(sorted(set(broken))))
