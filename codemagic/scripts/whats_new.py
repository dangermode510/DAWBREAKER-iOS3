#!/usr/bin/env python3
"""What's new in this build, read from the changelog (docs/STATUS.md).

    whats_new.py APP_FILE TESTFLIGHT_FILE

Every change is a "## Title (date)" entry at the top of docs/STATUS.md. The entries that are
new since the last successful Codemagic build of this workflow ($CM_PREVIOUS_COMMIT) go into this
build; when that commit isn't known (first build, shallow clone) the latest entries are used.

APP_FILE        the full entries, bundled into the app (Settings › General › What's New).
TESTFLIGHT_FILE the titles and first lines, at most 4000 characters (TestFlight's "What to Test").
Run from the repository root.

Entries are plain feature notes: they never quote or name the person who asked for a change.
"""
import os
import re
import subprocess
import sys

CHANGELOG = "docs/STATUS.md"
FALLBACK_ENTRIES = 8
APP_ENTRIES_MAX = 40
TESTFLIGHT_LIMIT = 4000


def entries(text):
    """[(title, [body lines])] for every "## " entry, in file order (newest first)."""
    found, current = [], None
    for line in text.splitlines():
        if line.startswith("## "):
            current = (line[3:].strip(), [])
            found.append(current)
        elif current is not None:
            current[1].append(line.rstrip())
    return found


def plain(line):
    """Markdown emphasis and code marks off, so the text reads clean in the app and TestFlight."""
    line = re.sub(r"\*\*(.+?)\*\*", r"\1", line)
    line = re.sub(r"`([^`]*)`", r"\1", line)
    return line


def same_entry(title):
    """A title without its "(…)" notes, so an entry whose date note was edited isn't new."""
    return re.sub(r"\s+", " ", re.sub(r"\([^()]*\)", "", title)).strip()


def previous_titles():
    commit = os.environ.get("CM_PREVIOUS_COMMIT", "").strip()
    if not re.fullmatch(r"[0-9a-fA-F]{7,64}", commit):
        return None
    try:
        old = subprocess.run(["git", "show", f"{commit}:{CHANGELOG}"], capture_output=True, text=True, check=True).stdout
    except (subprocess.CalledProcessError, OSError):
        return None
    return {same_entry(title) for title, _ in entries(old)}


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    app_path, testflight_path = sys.argv[1], sys.argv[2]
    all_entries = entries(open(CHANGELOG, encoding="utf-8").read())
    seen = previous_titles()
    new = [e for e in all_entries if seen is not None and same_entry(e[0]) not in seen]
    since = "since the last build"
    if not new:
        new = all_entries[:FALLBACK_ENTRIES]
        since = "latest changes"
    new = new[:APP_ENTRIES_MAX]

    app_lines = []
    for title, body in new:
        app_lines.append("## " + plain(title))
        app_lines += [plain(b) for b in body if b.strip()]
        app_lines.append("")
    os.makedirs(os.path.dirname(os.path.abspath(app_path)), exist_ok=True)
    with open(app_path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(app_lines).strip() + "\n")

    # TestFlight: each title, then its first bullet, until the 4000-character limit.
    parts = []
    for title, body in new:
        first = next((plain(b)[2:].strip() for b in body if b.startswith("- ")), "")
        if len(first) > 300:
            first = first[:297].rstrip() + "..."
        parts.append("• " + plain(title) + (("\n  " + first) if first else ""))
    text = ""
    for i, part in enumerate(parts):
        more = f"\n\n(+{len(parts) - i} more in Settings › General › What's New)"
        candidate = (text + "\n\n" + part) if text else part
        if len(candidate) + len(more) > TESTFLIGHT_LIMIT:
            text += more
            break
        text = candidate
    with open(testflight_path, "w", encoding="utf-8") as handle:
        handle.write(text[:TESTFLIGHT_LIMIT])
    print(f"What's new: {len(new)} changelog entries ({since}).")


if __name__ == "__main__":
    main()
