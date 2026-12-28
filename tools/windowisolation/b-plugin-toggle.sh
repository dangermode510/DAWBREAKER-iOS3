#!/bin/sh
# Execute the actual B and Shift-V Session methods, dock property observers, focused windows,
# full-screen state and hit-test rules on Linux. UIKit/AVFoundation storage is represented by
# a small state harness; the app's native Session self-tests cover the full Session as well.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$app" "$work" <<'PY'
from pathlib import Path
import sys
app,work=map(Path,sys.argv[1:])
def source(path): return (app/path).read_text()
def extract(path, needle):
    s=source(path)
    start=s.index(needle)
    opening=s.index('{',start)
    depth=1
    for cursor in range(opening+1,len(s)):
        depth+=(s[cursor]=='{')-(s[cursor]=='}')
        if depth==0: return s[start:cursor+1]
    raise AssertionError(needle)
def methods(path,names): return '\n'.join(extract(path,n) for n in names) + '\n'
s='import Foundation\nextension Session {\n'
s+=methods('Model/Session+Layout.swift',['func togglePluginArea()','var visibleCompactDock: Dock?','func updateCompactDockFocus(','func selectCompactDock(','var openDocks: [Dock]','func exitFullScreenForNewWindow()'])
s+=methods('Model/Session+TrackWindows.swift',['var openPluginWindows: [UUID]','var pluginWindowFrames: [UUID: CGRect]'])
s+=methods('Model/Session+PluginWindows.swift',['func pluginWindowShowing(','func togglePluginWindow(','func openPluginWindow(','func closePluginWindow(','func closeAllPluginWindows()','func bringPluginWindowToFront(','var hasPluginWindows: Bool','func tuckPluginWindows()','func showPluginWindows()','func togglePluginWindowFullScreen(','var fullScreenPluginWindow: UUID?'])
s+=methods('Model/Session+PopUpWindows.swift',['var hasPopUpWindows: Bool','func togglePopUpWindows()','func hidePopUpWindows()','func showPopUpWindows()'])
s+=methods('Model/Session+WindowStack.swift',['func raiseFloatingWindow(','func pressFloatingWindow(','var shownFloatingWindows: Set<FloatingWindowKind>','var pluginWindowsInFront: Bool'])
s+=methods('UI/DockClearance.swift',['var openFloatingWindowIDs: Set<FloatingWindowID>'])
s+='\n}'
(work/'actual.swift').write_text(s)
# Copy the actual observed dock/hidden properties into the state harness, minus Combine.
props=methods('Model/Session.swift',['var pluginAreaOpen = false','var popUpsHidden = false'])
(work/'properties.swift.txt').write_text(props)

# No separate B-state remains anywhere in production or the native tests. Show/hide must
# use the same global gate in the layer, full-screen modal, hit-test and dock clearance.
for path in app.rglob('*.swift'):
    s=path.read_text()
    assert 'pluginWindowsHiddenByQuickTrack' not in s, path
    assert 'pluginPopUpsHidden' not in s, path
layout=extract('Model/Session+Layout.swift','func togglePluginArea()')
for forbidden in ['edit(', 'engine', 'history', 'popUpsHidden', 'pluginWindowsTucked', 'openPluginWindows', 'pluginWindowFrames', 'pluginWindowFullScreen']:
    assert forbidden not in layout, forbidden
shift=extract('Model/Session+PopUpWindows.swift','func togglePopUpWindows()')
assert 'pluginAreaOpen' not in shift and 'visibleCompactDock' not in shift
hide=extract('Model/Session+PopUpWindows.swift','func hidePopUpWindows()')
assert 'pluginWindowFullScreen = false' in hide and hide.index('pluginWindowFullScreen = false') < hide.index('popUpsHidden = true')
assert 'pluginAreaOpen' not in hide and 'pluginWindowsTucked' not in hide
assert 'session.togglePluginArea()' in source('UI/AltShell.swift')
shortcuts=source('UI/Shortcuts.swift')
assert 'case "Plug-in area (track quick access)": session.togglePluginArea()' in shortcuts
assert 'Shortcut(.transport, "Plug-in area (track quick access)", "b", label: "B")' in shortcuts
assert 'Shortcut(.transport, "Pop-up Windows (hide; again brings them back)", "v", .shift, label: "Shift-V")' in shortcuts
assert 'case "Pop-up Windows (hide; again brings them back)":\n            session.togglePopUpWindows()' in shortcuts
# Native full-screen modal still uses the original, shared GameController shortcut path;
# the shifted V cannot become a BreaKing pad or musical-typing command.
keys=source('UI/KeyHost.swift')
assert 'if down([.leftShift, .rightShift]) { mods.insert(.shift) }' in keys
assert 'sc.modifiers == mods' in keys and 'fireOnce(s, source: .gameController)' in keys
assert 'guard (typingActive || nitrousTypingActive), s.modifiers.isEmpty else { return false }' in keys
assert 'var isPadKey: Bool { modifiers.isEmpty' in shortcuts
f=source('UI/FloatingPluginWindows.swift')
assert '.motion(.window, open: !session.popUpsHidden)' in f
assert f.index('if session.popUpsHidden') < f.index('let layout = session.pluginWindowLayout(in: size)')
assert 'if !pluginWindowsTucked {' in extract('UI/DockClearance.swift','var openFloatingWindowIDs: Set<FloatingWindowID>')
assert 'session.popUpsHidden ? [] : session.openFloatingWindowIDs' in source('UI/DockClearance.swift')
assert 'session.pluginWindowFullScreen && session.fullScreenPluginWindow != nil && !session.popUpsHidden' in source('UI/RootView.swift')
print('B / Shift-V source checks: actual shortcut routes, one popup gate, floating/fullscreen/clearance/focus gates passed')
PY
cat > "$work/harness.swift" <<'SWIFT'
import Foundation
enum FloatingWindowFrames {
    static var frames: [FloatingWindowID: CGRect] = [:]
}
final class Session {
    enum Dock: CaseIterable { case editor, plugins, mixer }
    enum Focus { case tracks, editor, mixer }
    var maximizedDock: Dock?
    var editorOpen = false
    var mixerPaneOpen = false {
        didSet { if mixerPaneOpen != oldValue { updateCompactDockFocus(.mixer, opened: mixerPaneOpen) } }
    }
    var compactDockLayoutActive = false
    var compactDockFocus: Dock?
    var focus: Focus = .tracks
    func setKeyFocus(_ x: Focus) { focus = x }
    var openRackChannelID: UUID? = nil, rackOpenedPluginArea = false, rackFloating = true
    struct Controller { func releaseAll(session: Session) { session.releases += 1 } }
    let nitrousPerformance = Controller()
    var releases = 0, sequencerFollows = 0
    func followSequencerWindow() { sequencerFollows += 1 }
SWIFT
cat "$work/properties.swift.txt" >> "$work/harness.swift"
cat >> "$work/harness.swift" <<'SWIFT'
    var pluginWindowsTucked = false
    var pluginWindowFullScreen = false
    var windowStack = WindowStack()
    var track: UUID?
    var trackWindows = TrackWindows()
    var owners: [UUID: UUID] = [:]
    var shownPluginWindows: [UUID] { trackWindows.shownPlugins(focus: track) { owners[$0] } }
    var floatingSequencerID: UUID? = nil, floatingRackID: UUID? = nil
    var expressionOpen = false, quickQuantizeOpen = false, stripSilenceOpen = false
    var bounceInPlaceOpen = false, modulationOpen = false, playSurfaceOpen = false
    struct Engine {
        var deferredPluginTracks: Set<UUID> = []
        mutating func apply(_ p: Int) {}
    }
    var engine = Engine(), project = 0, structureVersion = 0
    var pluginWindowOpenOrder: [UUID: Int] = [:], pluginWindowOpenCounter = 0
    var tuneNotesPages: Set<UUID> = []
    func isPitchLine(_ id: UUID) -> Bool { false }
    func notePluginOpened(_ id: UUID) {}
    func forgetPluginOpened(_ id: UUID) {}
    func focusOwner(ofPlugin id: UUID) { track = owners[id] }
    struct Place { let channelID: UUID }
    func pluginPlace(_ id: UUID) -> Place? { owners[id].map { Place(channelID: $0) } }
    var messages: [String] = []
    func flash(_ msg: String) { messages.append(msg) }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0
func check(_ ok: Bool, _ name: String) {
    guard ok else { fatalError(name) }; passed += 1
}
let a = UUID(), b = UUID(), m = UUID(), au = UUID(), instrument = UUID(), closed = UUID()
let rect = CGRect(x: 40, y: 40, width: 600, height: 350)
let hit = CGPoint(x: 100, y: 100)
for compact in [false,true] {
    for initialDock in [false,true] {
        for globalHidden in [false,true] {
            for tucked in [false,true] {
                for otherTrack in [false,true] {
                    let s = Session()
                    s.pluginAreaOpen = initialDock
                    s.compactDockLayoutActive = compact
                    s.mixerPaneOpen = true
                    s.track = a
                    s.owners = [m:a,au:a,instrument:b,closed:a]
                    s.trackWindows.plugins = [m,au,instrument]
                    s.trackWindows.pluginFrames = [m:rect,au:rect.offsetBy(dx:700,dy:0),instrument:rect]
                    s.popUpsHidden = globalHidden; s.pluginWindowsTucked = tucked
                    s.playSurfaceOpen = true; s.floatingRackID = a; s.floatingSequencerID = a
                    s.expressionOpen = true; s.quickQuantizeOpen = true; s.stripSilenceOpen = true
                    s.bounceInPlaceOpen = true; s.modulationOpen = true
                    let saved = s.trackWindows
                    let expectVisible = !globalHidden && !tucked
                    let follows = s.sequencerFollows, releases = s.releases
                    // Compact: B on another selected tab reveals Quick Track first, not closes it.
                    if compact && initialDock {
                        s.selectCompactDock(.mixer)
                        s.togglePluginArea()
                        check(s.pluginAreaOpen && s.visibleCompactDock == .plugins, "compact B reveal")
                        check(s.popUpsHidden == globalHidden && s.pluginWindowsTucked == tucked, "compact B reveal preserves pop-up state")
                    }
                    s.togglePluginArea()
                    check(s.pluginAreaOpen != initialDock, "B toggles only dock")
                    check(s.trackWindows == saved, "B never closes or moves a plug-in")
                    check(s.mixerPaneOpen && s.playSurfaceOpen && s.floatingRackID == a && s.floatingSequencerID == a, "other windows unchanged")
                    check(s.popUpsHidden == globalHidden && s.pluginWindowsTucked == tucked, "manual visibility independent")
                    check(s.sequencerFollows == follows && s.releases == releases, "B doesn't trigger Shift-V's release/follow callbacks")
                    check(s.pluginWindowShowing(m) == expectVisible && s.pluginWindowShowing(au) == expectVisible, "B has no effect on visible faces")
                    check(s.shownFloatingWindows.contains(.plugins) == expectVisible, "window ownership follows actual presentation")
                    check(s.openFloatingWindowIDs.contains(.plugin(m)) == !tucked, "clearance includes open plugin faces independent of B")

                    // Shift-V alternates the global gate with either dock state. The actual open
                    // windows stay saved; all other pop-up types still follow the global toggle.
                    let dockWas = s.pluginAreaOpen, compactWas = s.visibleCompactDock
                    s.togglePopUpWindows()
                    check(s.popUpsHidden != globalHidden && s.pluginAreaOpen == dockWas && s.visibleCompactDock == compactWas, "Shift-V toggles only pop-ups")
                    check(s.pluginWindowShowing(m) == (globalHidden && !tucked), "Shift-V truly changes face visibility if untucked")
                    check(s.trackWindows == saved && s.pluginWindowsTucked == tucked, "Shift-V preserves frames and manual HIDE")
                    check(s.floatingRackID == a && s.floatingSequencerID == a && s.expressionOpen && s.quickQuantizeOpen && s.stripSilenceOpen && s.bounceInPlaceOpen && s.modulationOpen && s.playSurfaceOpen, "other pop-ups remain open")
                    check(s.shownFloatingWindows.contains(.rack) == globalHidden && s.shownFloatingWindows.contains(.sequencer) == globalHidden, "other popup visibility remains global")
                    s.togglePopUpWindows()
                    check(s.popUpsHidden == globalHidden && s.pluginAreaOpen == dockWas && s.visibleCompactDock == compactWas, "second Shift-V restores independently")

                    // A stale sampled frame from a tucked or different-track face must never
                    // raise it or steal the rack's keyboard focus while transitioning.
                    if otherTrack { s.track = b }
                    let id = otherTrack ? instrument : m
                    check(s.pluginWindowShowing(id) == expectVisible, "focused track's faces use same popup rule")
                    check(!s.pluginWindowShowing(otherTrack ? m : instrument) && !s.pluginWindowShowing(closed), "never show unrelated or closed windows")
                    s.windowStack = WindowStack()
                    FloatingWindowFrames.frames = [.plugin(otherTrack ? m : instrument):rect,.window(.rack):rect]
                    s.pressFloatingWindow(at: hit)
                    check(globalHidden ? s.windowStack.order.last == .plugins : s.windowStack.order.last == .rack, "stale unfocused face cannot steal a rack press")
                    s.windowStack = WindowStack()
                    FloatingWindowFrames.frames = [.plugin(id):rect,.window(.rack):rect]
                    s.pressFloatingWindow(at: hit)
                    check(globalHidden || s.windowStack.order.last == (tucked ? .rack : .plugins), "only shown faces can intercept a rack press")
                    // Explicit open restores a tucked/hidden plugin without creating a new dock
                    // or face; toggle on a visible card closes, not hides, specifically that one.
                    s.openPluginWindow(id)
                    check(s.pluginAreaOpen == dockWas && s.pluginWindowShowing(id) && !s.pluginWindowsTucked && !s.popUpsHidden, "explicit reopen independent of dock")
                    check(s.trackWindows.pluginFrames == saved.pluginFrames, "reopen preserves placed frames")
                    s.togglePluginWindowFullScreen(id)
                    check(s.pluginWindowFullScreen && s.fullScreenPluginWindow == id, "full-screen presentation available with either B state")
                    s.togglePopUpWindows()
                    check(!s.pluginWindowFullScreen && s.popUpsHidden && s.pluginAreaOpen == dockWas, "Shift-V dismisses full-screen modal independently")
                    s.togglePopUpWindows()
                    check(!s.pluginWindowFullScreen && s.pluginWindowShowing(id) && s.trackWindows.pluginFrames == saved.pluginFrames && s.pluginAreaOpen == dockWas, "Shift-V returns modal to saved floating frame")
                    s.togglePluginWindow(id)
                    check(!s.trackWindows.plugins.contains(id), "second card tap closes visible face normally")
                    s.togglePluginArea()
                    check(!s.pluginWindowShowing(id), "B cannot resurrect explicitly closed face")
                }
            }
        }
    }
}
// No open windows: the toggle never opens a dock or creates a pop-up. If the user closed the
// last hidden window by other means, Shift-V clears its hidden state on the next press.
let empty = Session()
empty.togglePopUpWindows()
check(!empty.popUpsHidden && !empty.pluginAreaOpen && empty.messages.last == "NO POP-UP WINDOWS OPEN", "empty Shift-V no-op")
empty.popUpsHidden = true
empty.togglePopUpWindows()
check(!empty.popUpsHidden && !empty.pluginAreaOpen && empty.trackWindows.plugins.isEmpty, "hidden empty state clears")
// Existing docked rack behavior is preserved; a floating rack never closes with B.
let rack = Session()
rack.pluginAreaOpen = true; rack.openRackChannelID = a; rack.rackOpenedPluginArea = true; rack.rackFloating = false
rack.togglePluginArea()
check(rack.openRackChannelID == nil && !rack.rackOpenedPluginArea, "closing the docked FX rack remains dock behavior")
rack.pluginAreaOpen = true; rack.openRackChannelID = a; rack.rackFloating = true; rack.floatingRackID = a
rack.togglePluginArea()
check(rack.openRackChannelID == a && rack.floatingRackID == a && !rack.popUpsHidden, "closing B leaves the floating rack")
print("B / Shift-V pop-up independence: \(passed) passed")
SWIFT
"$swiftc" -swift-version 5 -O "$app/Model/TrackWindows.swift" "$app/Model/WindowStack.swift" "$app/Model/PopUpWindows.swift" "$work/harness.swift" "$work/actual.swift" "$work/main.swift" -o "$work/b-window"
"$work/b-window"
