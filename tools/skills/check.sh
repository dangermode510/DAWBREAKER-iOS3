#!/bin/bash
# Verifies that every design and code skill in .agents/skills/ is the publisher's original:
# each file's Git blob ID and mode must match the pinned upstream revision listed in
# .agents/skills/SOURCES.md, no upstream file may be missing and no extra file may be present.
# Needs network access to github.com (fetches trees only, no file contents it does not need).
# Usage: tools/skills/check.sh
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
skills="$root/.agents/skills"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# repo  revision  upstream-directory  installed-directory
pins="emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/apple-design apple-design
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/animation-performance animation-performance
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/gestures gestures
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/ask-emil ask-emil
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/break-ui break-ui
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/choreograph choreograph
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/animate animate
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/write-swift write-swift
emilkowalski/skills f2a50de0df80919bea4a498af1c7d2b38bce5ebf skills/emil-design-eng emil-design-eng
arla6ka/design.how 1ce5304466db2ba47a7a7524603e86df77c702bd skills/ui-review ui-review
pbakaus/impeccable f3df242207f1eeebed68e14c42966ba775019fca .agents/skills/impeccable impeccable"

fail=0
while read -r repo rev src dst; do
  clone="$work/${repo//\//_}"
  if [ ! -d "$clone" ]; then
    if ! git clone -q --filter=blob:none --no-checkout "https://github.com/$repo" "$clone" 2>/dev/null; then
      echo "FAIL $dst: could not reach github.com/$repo, nothing verified"; fail=1; continue
    fi
  fi
  if ! git -C "$clone" cat-file -e "$rev^{commit}" 2>/dev/null; then
    echo "FAIL $dst: revision $rev not found upstream"; fail=1; continue
  fi
  bad=0; n=0
  while read -r mode _ sha path; do
    rel=${path#"$src"/}; f="$skills/$dst/$rel"; n=$((n + 1))
    if [ ! -f "$f" ]; then echo "  missing $dst/$rel"; bad=1; continue; fi
    [ "$(git hash-object "$f")" = "$sha" ] || { echo "  changed $dst/$rel"; bad=1; }
    if [ "$mode" = 100755 ] && [ ! -x "$f" ]; then echo "  not executable $dst/$rel"; bad=1; fi
  done < <(git -C "$clone" ls-tree -r "$rev" -- "$src")
  while read -r rel; do
    git -C "$clone" cat-file -e "$rev:$src/$rel" 2>/dev/null || { echo "  extra $dst/$rel"; bad=1; }
  done < <(cd "$skills/$dst" && find . -type f | sed 's|^\./||')
  if [ "$bad" = 0 ] && [ "$n" -gt 0 ]; then echo "ok   $dst ($n files, $repo@${rev:0:7})"
  else echo "FAIL $dst"; fail=1; fi
done <<< "$pins"

[ "$fail" = 0 ] && echo "skills: all match their publishers" || echo "skills: FAILED"
exit $fail
