#!/bin/sh
# Other companies' and products' names (tools/names/forbidden.txt) must never appear anywhere in
# the repository: code, comments, UI text, presets, kits, docs, tools, the site.
# Usage: tools/names/check.sh
here=$(cd "$(dirname "$0")" && pwd)
exec python3 "$here/check.py"
