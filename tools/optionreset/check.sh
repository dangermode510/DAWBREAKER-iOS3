#!/bin/sh
# ⌥-click reset (UI/OptionClickReset.swift): every control whose double-tap puts it back to its
# default takes ⌥-click for the same reset. Source rules (no Xcode): each reset double-tap below
# has an optionClickReset (or, for knobs, OptionClick.claim in the knob's tap) beside it with the
# same action, and the ⌥ press used is claimed so the tool pie stays shut.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
fail=0
rule() { if eval "$1"; then :; else echo "  FAIL $2"; fail=1; fi; }
f="$app/UI/OptionClickReset.swift"
rule 'grep -q "s.optionUsedForOther = true" "$f"' "the ⌥ press used for a reset must not open the tool pie"
rule 'grep -q "guard OptionClick.claim() else { return }" "$f"' "a plain click must never reset"
rule 'grep -q "if let onDoubleTap, OptionClick.claim()" "$app/UI/KnobTurn.swift"' "knobs: ⌥-click runs the knob's double-tap reset"
pair() {  # file, double-tap action, ⌥-click action
  rule "grep -qF '$2' '$app/$1' && grep -qF '$3' '$app/$1'" "$1: ⌥-click resets like its double-tap"
}
pair UI/KnobTurn.swift '.onTapGesture(count: 2) { onBegin(); onChange(defaultPosition); onEnd() }' '.optionClickReset { onBegin(); onChange(defaultPosition); onEnd() }'
pair UI/AltShell.swift '.onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }' '.optionClickReset { onBegin(); decibels = 0; onEnd() }'
pair UI/FaderDock.swift '.onTapGesture(count: 2) { onBegin(); decibels = resetDecibels; onEnd() }' '.optionClickReset { onBegin(); decibels = resetDecibels; onEnd() }'
pair UI/Hardware.swift 'onBegin(); decibels = 0; onEnd()' '.optionClickReset { onBegin(); decibels = 0; onEnd() }'
pair UI/InspectorValueKey.swift '.onTapGesture(count: 2) { if value != defaultValue { set(defaultValue, false) } }' '.optionClickReset { if value != defaultValue { set(defaultValue, false) } }'
pair UI/ClipGainSliderView.swift '.simultaneousGesture(TapGesture(count: 2).onEnded { resetGain() })' '.optionClickReset { resetGain() }'
rule 'grep -q "session.changeClipGain(regionID: region.id, trackID: track.id, by: nil)" "$app/UI/ClipGainSliderView.swift"' "clip gain resets to unity through the shared action"
[ $fail = 0 ] && echo "optionreset: pass" || { echo "optionreset: FAIL"; exit 1; }
