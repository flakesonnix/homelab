#!/usr/bin/env python3
"""Validate the shipped DokuWiki handbook without a running web server."""

import re
import sys
from pathlib import Path


def validate(root):
    root = Path(root)
    directory = root / "hosts/mireo/wiki-pages"
    pages = {
        ":".join(path.relative_to(directory).with_suffix("").parts): path
        for path in directory.rglob("*.txt")
    }
    errors = []
    graph = {}
    for page_id, path in sorted(pages.items()):
        text = path.read_text(encoding="utf-8")
        if not re.fullmatch(r"[a-z0-9_]+(?::[a-z0-9_]+)*", page_id):
            errors.append(f"{page_id}: noncanonical page ID")
        if not text.endswith("\n"):
            errors.append(f"{page_id}: missing final newline")
        if page_id.rsplit(":", 1)[-1] != "sidebar" and not re.match(r"====== .+ ======\n", text):
            errors.append(f"{page_id}: missing page title")
        if len(re.findall(r"^====== .+ ======$", text, re.M)) > 1:
            errors.append(f"{page_id}: multiple page titles")
        if len(re.findall(r"<code(?: [^>]*)?>", text)) != text.count("</code>"):
            errors.append(f"{page_id}: unbalanced code blocks")
        # Literal examples are not navigation links.
        prose = re.sub(r"<(code|file|nowiki)\b[^>]*>.*?</\1>", "", text, flags=re.S)
        targets = set()
        for raw in re.findall(r"\[\[([^]|]+)(?:\|[^]]*)?\]\]", prose):
            if re.match(r"(?:https?://|mailto:)", raw):
                continue
            target = raw.split("#", 1)[0]
            if not target:
                target = page_id
            elif target.startswith(":"):
                target = target[1:]
            else:
                # Shipped links must be explicit, independent of namespace.
                errors.append(f"{page_id}: use an absolute internal link: {raw}")
            if target not in pages:
                errors.append(f"{page_id}: missing link target {target}")
            if page_id.startswith("en:") and target in pages and not target.startswith("en:"):
                errors.append(f"{page_id}: English navigation leaves its language: {target}")
            targets.add(target)
        graph[page_id] = targets
        for line in prose.splitlines():
            if re.match(r"(?:Quellen?|Sources?):", line):
                for source in re.findall(r"''([^']+)''", line):
                    if not (root / source).is_file():
                        errors.append(f"{page_id}: missing source file {source}")
    if "start" not in pages or "sidebar" not in pages:
        errors.append("start and sidebar are required")
    multilingual = any(page.startswith("en:") for page in pages)
    if multilingual:
        for page_id in sorted(pages):
            counterpart = page_id[3:] if page_id.startswith("en:") else "en:" + page_id
            if counterpart not in pages:
                errors.append(f"{page_id}: missing translation {counterpart}")
    reachable = set()
    todo = ["start", "sidebar"]
    if multilingual:
        todo += ["en:start", "en:sidebar"]
    while todo:
        current = todo.pop()
        if current in reachable:
            continue
        reachable.add(current)
        todo.extend(graph.get(current, set()) - reachable)
    for page_id in sorted(pages.keys() - reachable):
        errors.append(f"{page_id}: unreachable from start/sidebar")
    return errors, len(pages)


if __name__ == "__main__":
    failures, count = validate(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1])
    if failures:
        sys.exit("\n".join(failures))
    print(f"Wiki OK: {count} pages; internal links, navigation, sources and code blocks valid.")
