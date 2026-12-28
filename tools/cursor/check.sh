#!/bin/sh
# Intelligent Cursor on Linux (no Xcode): the pure rules in Model/CursorRules.swift and the
# shapes in Model/CursorGlyphs.swift (R CURSOR). Every editor's press reads the same rule the
# pointer shows, so the checks walk each rule over every tool, key and zone: the shape shown is
# the action taken, a press holds its shape, zones don't flicker at a border, the top view wins,
# Contextual Tool Switching off (or a finger) leaves the old actions exactly. Then the shapes
# (wound one way, small, hot spot inside), the cost, and source rules: the editors' drags switch
# on the rules, one touch-free layer draws editor shapes, nothing runs on the audio thread.
# Usage: tools/cursor/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

{ echo "import Foundation"
  awk '/^enum EditTool/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum TrackTool/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum RegionEdge/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum ToolWindow /,/^}/' "$app/Model/Regions.swift"
  awk '/^enum AudioEditorTool/,/^}/' "$app/Model/AudioEditing.swift"
  awk '/^extension AudioEditorTool/,/^}/' "$app/Model/AudioEditing.swift"
  grep '^enum RegionKind' "$app/Model/Regions.swift"
  awk '/^struct MarqueeRange/,/^}/' "$app/Model/Regions.swift"
  cat <<'SWIFT'
struct Region {
    var id = UUID()
    var startBeats: Double
    var lengthBeats = 8.0
    var offsetBeats = 1.0
    var kind: RegionKind = .audio
    var looped = false
    var loopLengthBeats: Double = 0
    var audioLoopAnchorBeats: Double? = nil
    var fadeInBeats = 1.0
    var fadeOutBeats = 1.0
    var source = UUID()
    var endBeats: Double { startBeats + lengthBeats }
SWIFT
  grep '^    static let minimumPieceBeats' "$app/Model/Regions.swift"
  awk '/^    var audioLoopPeriod:/{copy=1} copy && /^    mutating func setLooping/{exit} copy{print}' "$app/Model/Regions.swift"
  echo "}"
} > "$work/types.swift"
"$swiftc" -O "$app/Model/CursorRules.swift" "$app/Model/CursorGlyphs.swift" "$app/Model/ClipGain.swift" "$app/Model/GestureShieldRule.swift" \
  "$work/types.swift" "$here/main.swift" -o "$work/cursor"
"$work/cursor"

# The same entry points as the user: Option pie, Cmd-C, Delete, Ctrl-Shift arrows and Space.
grep -qF 'touch ? window.pieTools : window.secondaryPieTools' "$app/Model/Session+Tools.swift"
grep -qF 'if session.keyFocus == .tracks, let m = session.tracksMarquee { session.isolateMarquee(m) }' "$app/UI/Shortcuts.swift"
grep -qF 'if let m = tracksMarquee { deleteMarquee(m); return }' "$app/Model/Session+Notes.swift"
grep -qF 'Shortcut(.editing, "Raise Clip Gain", .upArrow, [.control, .shift]' "$app/UI/Shortcuts.swift"
grep -qF 'Shortcut(.editing, "Lower Clip Gain", .downArrow, [.control, .shift]' "$app/UI/Shortcuts.swift"
grep -qF 'play(fromBeat: keyFocus == .tracks ? marqueeInsertionBeat : nil)' "$app/Model/Session+Transport.swift"
grep -qF 'RubberBandDrag.finishMarquee' "$app/UI/TracksRegionView.swift"
grep -qF 'RubberBandDrag.finishMarquee' "$app/UI/TracksLane.swift"
grep -qF 'session.tapTracksMarquee(atBeat:' "$app/UI/TracksLane.swift"
grep -qF 'session.tapTracksMarquee(atBeat:' "$app/UI/TracksRegionView.swift"
echo "R MARQUEE: arrangement entry points wired"
# Source rules.
bad=0
rule() { if ! eval "$1"; then echo "  FAIL R CURSOR SOURCE: $2"; bad=1; fi; }
region="$app/UI/TracksRegionView.swift"; grid="$app/Editors/RollNoteGrid.swift"
lane="$app/UI/AutomationLaneView.swift"; ae="$app/Editors/AudioEditorView.swift"; tc="$app/UI/ToolCursor.swift"
rule '[ $(grep -c "ClipPointerRule.action(" "$region") -ge 2 ]' "a clip's press and its pointer must both read ClipPointerRule"
rule 'grep -q "sticky: CursorEngine.shared.stickyClip(region.id)" "$region"' "a clip press must read the zone the pointer showed"
rule '! grep -q "RegionEdge.hit(" "$region"' "the clip drag must not decide its edges apart from the rule"
rule '[ $(grep -c "RollPointerRule.action(" "$grid") -ge 2 ]' "the piano roll's press and its pointer must both read RollPointerRule"
rule 'grep -q "switch pressAction(at: g.startLocation, pts, h)" "$lane"' "the automation press must switch on the rule the pointer shows"
rule 'grep -q "AudioEditorPointerRule.cursor(" "$ae"' "the audio editor's pointer must read its rule"
rule '! grep -q "addSubview\|UIImageView" "$tc" "$app/UI/CursorEngine.swift"' "cursor replacement may never intercept touches"
rule 'grep -q "RightClickRule.tool(in: w, rightHeld: PressDown.rightHeld" "$app/Model/Session+Tools.swift"' "every press must read the right button's tool (R RIGHT CLICK)"
rule 'grep -q "if g === rightClick, !PressDown.rightPressOpensMenu { return false }" "$app/UI/DAWMenu.swift"' "a right-click used as a tool or tool pie must open no menu"
rule 'grep -q "if PressDown.kind == .pointer { rightButton(event) }" "$tc"' "the right button must be decided before the press latches its shape"
rule '! grep -rq "CursorEngine\|ToolCursor" "$app/Engine"' "nothing on the audio side may touch the cursor"
rule 'grep -q "if PressDown.kind == .pointer { ToolCursor.shared.pressBegan() }" "$tc"' "a trackpad press must hold its shape"
rule 'grep -q "ToolCursor.shared.pressEnded()" "$tc"' "letting go must free the shape"
rule 'grep -q "if PressDown.kind == .pointer { ToolCursor.shared.pressMoved(to: f.location(in: nil)); return }" "$tc"' "a click-drag must carry the drawn pointer with it (trim, fade, knob turn)"
rule 'grep -q "renderedID != nil && CursorEngine.shared.latch.isHeld" "$tc"' "a press that began with the drawn pointer keeps it when the editor hover ends"
rule 'grep -q "PointerMoveWatcher(target: self, action: #selector(pointerMoved(_:)))" "$tc"' "the window must watch pointer moves so a stuck shape lets go"
rule '[ $(grep -c "live: true)" "$region" "$grid" "$lane" "$ae" | grep -c ":1") -eq 4 ]' "every editor hover that reports per move must claim live (CursorFreshness)"
rule 'grep -q "return FixedCursorRule.shown(claim: hovered, tool: shownTool, resizeHandle: ToolCursor.resizePointer)" "$tc"' "Fixed cursor shapes must show the tool, controls and borders (FixedCursorRule)"
rule 'grep -q "FixedCursorRule.pressed(claim: engine.pickClaim(at: lastLocation)" "$tc"' "a Fixed press must hold the shape of the job it starts"
rule '[ $(grep -c "ToolCursor.shared.controlGrabbed(" "$app/UI/KnobTurn.swift") -ge 2 ] && [ $(grep -l "controlGrabbed(.fader)" "$app/UI/AltShell.swift" "$app/UI/FaderDock.swift" "$app/UI/Hardware.swift" | wc -l) -eq 3 ]' "turning a knob or moving a fader must show its shape, in the mixer too"
rule 'grep -q "\.cursorZone(cursor)" "$app/UI/KnobTurn.swift"' "every turning knob shows the rotary pointer"
rule 'grep -q "\.cursorZone(.parameter)" "$app/UI/KnobTurn.swift"' "every short slider shows the parameter pointer"
rule '! grep -q "cursorZone" "$app/UI/ShownScrollBar.swift"' "scroll bars keep the system arrow"
rule '[ $(grep -l "\.cursorZone(.fader)" "$app"/UI/*.swift | wc -l) -ge 3 ]' "faders share the fader pointer"
rule '! grep -q "cursorZonesMixer" "$app/UI/RootView.swift" "$app/UI/CursorEngine.swift"' "the mixer must no longer disable cursor zones"
rule 'grep -q "AltFader(" "$app/UI/AltMixer.swift" && grep -q "\.cursorZone(.fader)" "$app/UI/AltShell.swift"' "mixer faders must claim the fader pointer"
rule 'grep -q "\\.cursorZone(.fader)" "$app/UI/FaderDock.swift"' "the Fader window's fader shows the fader pointer"
rule 'grep -q "CursorEngine.shared.claim(s, CursorClaim(kind: kind" "$app/UI/CursorEngine.swift"' "all controls including mixer controls must claim their shapes"
rule 'grep -q "ScrollMotion.movingArea(now: ProcessInfo.processInfo.systemUptime) == .mixer" "$app/UI/CursorEngine.swift"' "a mixer scroll must do no cursor work"
rule '[ $(grep -c "guard !engine.quiet" "$app/UI/TracksRegionView.swift" "$app/Editors/RollNoteGrid.swift" "$app/UI/AutomationLaneView.swift" "$app/Editors/AudioEditorView.swift" | grep -c ":1") -eq 4 ]' "editor hovers use the mixer-scoped quiet gate"
rule 'grep -q "cursorZone(vertical ? .resizeV : .resizeH, level: CursorLevel.border)" "$app/UI/RootView.swift"' "panel borders show the resize pointer"
rule 'grep -q "cursorZone(.windowResize, level: CursorLevel.window)" "$app/UI/FloatingWindowChrome.swift"' "window corners show the window resize pointer"
rule 'grep -q "cursorMode = CursorMode(rawValue: string(\"cursorMode.v2\", \"\")) ?? .intelligent" "$app/Model/Settings.swift"' "Intelligent cursor shapes are the default"
rule 'grep -q "SettingsSection(header: \"Cursor\"" "$app/UI/SettingsAppPanes.swift"' "the settings section is missing"
rule 'grep -q "ToolCursor.shared.syncModifiers(event.modifierFlags)" "$tc"' "every press must read the keys held with it (⌘ never stuck)"
rule 'grep -q "syncModifiers(g.modifierFlags)" "$tc"' "every pointer move must read the keys held with it (⌘ never stuck)"
rule '[ $(grep -c "session.activeTrackTool" "$region") -ge 3 ] && ! grep -q "session.trackTool" "$region"' "a clip press must read the toolbar mode through ⌘ (activeTrackTool)"
rule 'grep -q "MomentaryToolRule.tool(main: main, secondary: cmdTool(w), cmdHeld: true)" "$app/Model/Session+Tools.swift"' "every window's ⌘ tool must come from MomentaryToolRule"
rule 'grep -q "if !keep { tracksCmdTool = t }" "$app/Model/Session+Tools.swift" && grep -q "if !keep { rollCmdTool = t }" "$app/Model/Session+Tools.swift" && grep -q "if !keep { audioEditorCmdTool = t }" "$app/Model/Session+Tools.swift"' "other editors retain secondary assignments when Pointer is picked; Tracks normalizes Pointer to Marquee"
rule 'grep -q "let next = CmdKeyRule.synced(now: cmdHeld, fromKey: cmdFromKey" "$app/Model/Session+Tools.swift" && grep -q "s.setCmdHeld(next, fromKey: !cmd.isEmpty)" "$app/UI/ToolCursor.swift" && grep -q "ToolCursor.shared.syncModifiers(mods)" "$app/Editors/RollWheelTake.swift"' "a pointer move may release only a ⌘ hold seen in flags, never one from a real key-down; the wheel reads its own keys"
app_swift="$app/DAWBREAKERApp.swift"; kh="$app/UI/KeyHost.swift"
rule 'grep -q "CmdKeyWatch.observe(event)" "$app_swift"' "every app event must pass the ⌘ watcher (sendEvent), whoever has the keyboard"
rule '[ $(grep -c "CmdKeyWatch.observe(event)" "$app_swift") -eq 1 ] && awk "/func dawbreakerSendEvent/,/^    }/" "$app_swift" | awk "/CmdKeyWatch.observe/{watch=NR} /CommandQGuard.take/{stop=NR} END {exit !(watch && stop && watch < stop)}"' "the ⌘ watcher must see the event before anything can swallow it"
rule 'grep -q "if !cancelled { session?.setCmdHeld(down) }" "$kh"' "a cancelled ⌘ press (focus moved, system overlay) must never release ⌘"
rule 'grep -q "keysUp(presses, with: event, cancelled: true)" "$kh"' "pressesCancelled must go through the cancel path"
rule 'grep -q "guard keyboardReportsCommand, let k = GCKeyboard" "$tc"' "the keyboard's ⌘ state is trusted only once it has reported ⌘"
rule 'grep -q "guard !optionUsedForOther, let w = toolWindowNow," "$app/Model/Session+Tools.swift"' "the ⌥ pie must open for the hovered editor"
rule 'grep -q "switch OptionKeyRule.onRelease(" "$app/Model/Session+Tools.swift" && ! grep -rq "pieHoldDelay" "$app"' "⌥ tap opens the pie, ⌥ hold is the copy key: no timer may open the pie on a hold"
rule 'grep -q "let w = s.pointerWindow else { return nil }" "$tc"' "the pointer's tool shape must be the window under it (what a click there does)"
rule 'grep -q "MomentaryCursorRule.shown(" "$tc"' "the real iPad pointer must use the same Command tool as the editing action"
rule 'grep -q "command: session?.cmdHeld == true" "$tc"' "Command must change the actual pointer appearance"
rule 'grep -q "CursorPick.winningClaim" "$app/UI/CursorEngine.swift"' "preserve control and window priorities while switching"
rule 'grep -A2 "        if overMixer(p) {" "$tc" | grep -q "MixerCursorRule.shown"' "Mixer shows only control claims and never editor tools"
rule 'grep -qF "KeyFocusFrames.frames[.mixer]" "$tc"' "Mixer uses its existing screen frame, no new hover gestures"
rule 'grep -q "if overMixer(p) != mixerBefore { claimsChanged() }" "$tc"' "crossing the mixer edge invalidates the pointer once"
rule '! grep -q "if mixer {" "$app/UI/CursorEngine.swift"' "Mixer must install its control hover zones"
rule 'grep -qF "guard !ToolCursor.shared.isPointerOverMixer else { return nil }" "$app/Model/Session+Tools.swift"' "Option pie never opens over the mixer"
rule 'grep -qF "return pointerWindow" "$app/Model/Session+Tools.swift"' "Option pie assigns the secondary to the hovered editor, not stale key focus"
rule 'grep -q "var isPointerOverMixer: Bool" "$tc"' "Mixer hover exclusion is shared with the Option pie"
rule '! grep -q "CADisplayLink\\|Timer.scheduledTimer\\|TimelineView" "$app/UI/ToolCursor.swift" "$app/UI/CursorEngine.swift"' "cursor switching adds no animation loop, polling timer or SwiftUI timeline"
rule 'grep -q "interaction?.invalidate()" "$tc"' "key transitions invalidate the actual UIKit pointer style"
rule 'grep -q "CursorEngine.shared.reresolve()" "$tc"' "modifiers re-resolve only existing hovered claims"
rule 'grep -q "session.focusedToolWindow == .tracks" "$region"' "the Tracks Clip Gain slider must stand aside while the editor has the focus"
rule 'grep -q "session.setCmdTool(t.editTool, window: .audioEditor)" "$ae" && grep -q "session.setCmdTool(t, window: .pianoRoll)" "$app/Editors/PianoRollView.swift" && grep -q "session.setCmdTool(.scissors, window: .tracks)" "$app/UI/TracksAreaView.swift" && ! grep -q "session.setTool(.pencil, window: .tracks)\|session.trackTool = .split" "$app/UI/TracksAreaView.swift"' "the pencil and scissors keys assign the secondary tool"
rule 'grep -q "if t != .pointer { audioEditorCmdTool = t }" "$app/Model/Session+Tools.swift"' "a picked audio editor tool must become its ⌘ tool"
rule 'grep -q "cmdReadout = bool(\"cmdReadout\", false)" "$app/Model/Settings.swift"' "the ⌘ Key Readout must be off by default"
rule 'grep -A1 "command: Bool, resizeHandle: Bool = false) -> CursorKind? {" "$app/Model/CursorRules.swift" | grep -q "if let contextual { return"' "with ⌘ held the Intelligent Cursor's claim (worked out from the ⌘ tool) must win over the plain tool icon"
rule 'grep -q "static let fadeBand = 20.0" "$app/Model/CursorRules.swift" && grep -q "static let handleDiameter = 12.0" "$app/Model/CursorRules.swift" && grep -A2 "private func fadeKey" "$app/UI/TracksRegionView.swift" | grep -q "Circle()"' "the fade handles must be big round circles with a wide catch band"
rule 'grep -q "layer.path = path.cgPath" "$tc" && grep -q "return UIPointerStyle.hidden()" "$tc"' "direct glyph rendering and native hiding"
rule 'grep -A4 "private func refreshNow()" "$tc" | grep -q "updateEditorGlyph()"' "stationary Command transitions repaint"
rule 'grep -q "window.hitTest(p, with: nil)" "$tc" && grep -q "host.addInteraction(local)" "$tc"' "bind suppression to the actual hit view"
rule 'grep -q "cursorEditorSurface(.tracks)" "$app/UI/TracksAreaView.swift" && grep -q "cursorEditorSurface(.audioEditor)" "$app/Editors/AudioEditorView.swift" && grep -q "cursorEditorSurface(.pianoRoll)" "$app/Editors/PianoRollView.swift"' "all editing scopes are registered independently of nested hover"
rule 'grep -q "cursorEditorTarget(.tracks" "$region" && grep -q "cursorEditorTarget(.tracks" "$lane" && grep -q "cursorEditorTarget(.pianoRoll" "$grid" && grep -q "cursorEditorTarget(.audioEditor" "$ae"' "all live editor action targets register through the native router"
rule 'grep -q "cursorEditorTarget(.pianoRoll)" "$app/Editors/VelocityLane.swift" && grep -q "cursorEditorTarget(.pianoRoll, level: CursorLevel.border)" "$app/Editors/PianoRollView.swift"' "velocity lane and roll scrollbar keep their own actual edit cursors"
rule 'grep -q "routeEditor(at: p)" "$tc" && grep -q "preparePointerPress(at: firstAt)" "$tc"' "native hover and click use the same editor route"
rule 'grep -q "CursorRoutingRule.target" "$app/UI/CursorEngine.swift" && grep -q "RollGestures.covers(v," "$app/UI/CursorEngine.swift"' "native geometry and shield isolation select the active edit target"
rule 'grep -q "return CursorRoutingRule.quiet(mixerMoving: true, overMixer: ToolCursor.shared.isPointerOverMixer)" "$app/UI/CursorEngine.swift"' "a mixer scroll does not disable editor cursors"
rule 'grep -q "if !(PressDown.isDown && PressDown.kind == .pointer) { pointerDeparted() }" "$tc"' "a click-drag must not lose its glyph when UIKit stops hover"
rule 'grep -q "v.isUserInteractionEnabled = false" "$app/UI/CursorEngine.swift" && grep -q "if overMixer { if !pressed { clear() }; return nil }" "$app/UI/CursorEngine.swift"' "editor markers take no touches and never scan on mixer scroll"
echo "cursor source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
