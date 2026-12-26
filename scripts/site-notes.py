#!/usr/bin/env python3
"""Regenerates the Release notes section of docs/index.html from release-notes/*.md.

  scripts/site-notes.py          rewrite the section
  scripts/site-notes.py --check  exit with an error if it's out of date

Notes are one-line paragraphs and "- " items. Links, **bold**, and `code` are supported.
next.md holds the notes for changes that aren't released yet.
"""
import html
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PAGE = ROOT / "docs/index.html"
START, END = "      <!-- release-notes:start -->\n", "      <!-- release-notes:end -->\n"


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r"\[([^\]]+)\]\((https?://[^)\s\"]+)\)", r'<a href="\2">\1</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    return re.sub(r"`(.+?)`", r"<code>\1</code>", text)


def section(path):
    title = "Next version" if path.stem == "next" else path.stem
    out, in_list = [f"      <div>\n        <h3>{title}</h3>\n"], False
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not lines:
        sys.exit(f"error: {path.relative_to(ROOT)} is empty")
    for line in lines:
        if line.startswith(("#", "* ", "> ")):
            sys.exit(f"error: {path.relative_to(ROOT)}: only paragraphs and \"- \" items are supported: {line}")
        is_item = line.startswith("- ")
        if is_item != in_list:
            out.append('        <ul class="soft">\n' if is_item else "        </ul>\n")
            in_list = is_item
        out.append(f"          <li>{inline(line[2:])}</li>\n" if is_item
                   else f'        <p class="soft">{inline(line)}</p>\n')
    if in_list:
        out.append("        </ul>\n")
    return "".join(out) + "      </div>\n"


def order(path):
    return [9999] if path.stem == "next" else [int(part) for part in path.stem.split(".")]


def main():
    notes = sorted((ROOT / "release-notes").glob("*.md"), key=order, reverse=True)
    page = PAGE.read_text(encoding="utf-8")
    if page.count(START) != 1 or page.count(END) != 1:
        sys.exit("error: docs/index.html must have one pair of release-notes markers")
    before, rest = page.split(START)
    after = rest.split(END)[1]
    updated = before + START + "".join(map(section, notes)) + END + after
    if "--check" in sys.argv[1:]:
        if updated != page:
            sys.exit("error: the site's release notes are out of date. Run scripts/site-notes.py.")
    else:
        PAGE.write_text(updated, encoding="utf-8")


main()
