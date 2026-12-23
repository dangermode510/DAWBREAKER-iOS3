#!/bin/sh
# Folding, movable menu sections (the audio clip menu) on Linux, no Xcode: compiles the real
# Model/MenuSectionOrder.swift and runs its rules (saved order merged with the menu's sections,
# where a held section lands, how the others slide aside, the drop agreeing with the slide).
# Then the wiring: the sections view, the hold-then-drag, the saved layout.
# Usage: tools/menusections/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = MenuSectionOrderSelfTest.failures()
for m in f { print("  FAIL " + m) }
print("menu sections: \(f.isEmpty ? "ok" : "\(f.count) failed")")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O "$app/Model/MenuSectionOrder.swift" "$work/main.swift" -o "$work/ms" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
"$work/ms"
fail=0
rule() { if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi; }
rule UI/DAWMenuSections.swift 'LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(' "a section moves only after a hold (a real press)"
rule UI/DAWMenuSections.swift 'MenuSectionOrder.merged(saved: layout.order(menu), known: sections.map(\.id))' "the saved order is merged with the menu's sections"
rule UI/DAWMenuSections.swift 'defaults.set(orders, forKey: "menuSections.order")' "the order is kept on this iPad"
rule UI/DAWMenuSections.swift 'defaults.set(folds, forKey: "menuSections.folded")' "the folds are kept on this iPad"
rule UI/DAWMenuSections.swift '.offset(y: isHeld ? heldDY : slide)' "the held section follows the pointer, the others slide aside"
rule UI/DAWMenuSections.swift '.accessibilityAction(named: "Move Up")' "VoiceOver can move a section"
rule UI/AudioClipMenu.swift 'DAWMenuSections(menu: "audioClip"' "the audio clip menu is drawn in sections"
[ $fail -eq 0 ] && echo "menu sections sources: ok"
exit $fail
