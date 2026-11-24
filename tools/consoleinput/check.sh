#!/bin/sh
# Console E knobs may stop responding after screen-recording/Control Center interrupts
# the window's press recognizer; taps still work. This protects lifecycle recovery
# without removing the guard against trackpad two-finger scrolling.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
cursor="$app/UI/ToolCursor.swift"
knobs="$app/UI/KnobTurn.swift"
console="$app/UI/AltConsoleE.swift"
mixer="$app/UI/AltMixer.swift"

has() { grep -Fq "$2" "$1" || { echo "FAIL: $3"; exit 1; }; }
absent() { if grep -Fq "$2" "$1"; then echo "FAIL: $3"; exit 1; fi; }

has "$console" 'ColorKnob(value: Binding(' "Console E knob should still use the stock ColorKnob"
has "$console" 'session.setParameter(instance: channelID' "Console E knob should still write its sound parameter"
has "$console" 'Button {' "Console E switches must retain their own tap interaction"
has "$mixer" 'DropDown(open: consoleOpen && state.consoleOn' "Only opened and powered Console E sections create controls"

has "$knobs" 'guard PressDown.grabMayStart(started: turn != nil)' "knobs must refuse two-finger trackpad scroll without a press"
has "$cursor" 'static func grabMayStart(started: Bool, pressed: Bool = PressDown.isDown) -> Bool { started || pressed }' "leave trackpad scroll protection intact"
has "$cursor" 'UIApplication.willResignActiveNotification' "Control Center interruption must clear touch tracking"
has "$cursor" 'UIApplication.didBecomeActiveNotification' "returning to the app must restore touch tracking"
has "$cursor" 'UIScreen.capturedDidChangeNotification' "recording starting without foreground change must restore touch tracking"
has "$cursor" 'private func restorePressTracking()' "capture state recovery must reinstall the press recognizer"
has "$cursor" 'window.removeGestureRecognizer(previous)' "old recognizer must be detached before replacement"
has "$cursor" 'window.addGestureRecognizer(next)' "replacement recognizer must be installed"
has "$cursor" 'func clearForInterruption()' "press state must clear after UIKit cancellation"
has "$cursor" 'KnobTurnActivity.releaseAll()' "the mixer scroll lock must be released on interruption"
has "$cursor" 'TrackReorderHold.end()' "interrupted track reorder must not keep the scroll locked"
has "$knobs" 'close()' "a disappearing Console E control should close its pending undo gesture"
# Check the exact drop-out cleanup directly instead of accidentally passing a
# grep pattern containing a literal backslash-n.
has "$knobs" '.onDisappear {' "knob gestures must clean up when the console folds"
has "$knobs" 'measureNow = false' "knob layout probe should clear on interruption"
has "$knobs" 'if wasTurning { onEnd() }' "closing a drag must close its undo gesture"
if command -v swiftc >/dev/null; then
    for f in "$cursor" "$knobs" "$console" "$mixer"; do swiftc -frontend -parse "$f"; done
fi
echo "Console E interruption recovery: source checks passed"
