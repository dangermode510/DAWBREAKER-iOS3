#!/bin/sh
# iPad-only compile errors in files no Linux check compiles: extra memberwise-init arguments and
# properties declared twice in one type (tools/uicalls/check.py).
here=$(cd "$(dirname "$0")" && pwd)
exec python3 -I "$here/check.py" "$@"
