#!/bin/sh
# Shell text floor: no shell label below 9 pt (UI/ShellTheme.swift ShellType). See check.py.
# Usage: tools/typescale/check.sh
here=$(cd "$(dirname "$0")" && pwd)
exec python3 "$here/check.py"
