#!/bin/sh
# Compile the actual graph and SlotNode on Linux, then test that a bypass keeps the insert time-aligned (impulses).
set -e
here=$(cd "$(dirname "$0")" && pwd)
MAIN="$here/main.swift" sh "$here/../dspsession/check.sh"
