#!/bin/sh
# Execute the actual B shortcut, focused-window and hit-test methods on Linux.
# Session's UIKit/AVFoundation storage is represented by a small state harness;
# the app's native session self-tests exercise full Session state too.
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
s+=methods('Model/Session+Layout.swift',['func togglePluginArea()','var visibleCompactDock: Dock?','func updateCompactDockFocus(','func selectCompactDock(','var openDocks: [Dock]'])
s+=methods('Model/Session+PluginWindows.swift',['var pluginPopUpsHidden: Bool','func pluginWindowShowing(','func togglePluginWindow('])
s+=methods('Model/Session+WindowStack.swift',['func raiseFloatingWindow(','func pressFloatingWindow(','var shownFloatingWindows: Set<FloatingWindowKind>','var pluginWindowsInFront: Bool'])
s+='\n}'
(work/'actual.swift').write_text(s)

# Every relevant presentation gate uses the same suppression state. No B-state in
# project persistence/undo, no new shortcut bindings or audio operations.
layout=extract('Model/Session+Layout.swift','func togglePluginArea()')
assert 'edit(' not in layout and 'engine' not in layout and 'history' not in layout
assert 'popUpsHidden =' not in layout and 'pluginWindowsTucked =' not in layout
assert 'openPluginWindows' not in layout and 'pluginWindowFrames' not in layout
p=source('Model/Session+PluginWindows.swift')
op=extract('Model/Session+PluginWindows.swift','func openPluginWindow(')
assert 'if pluginWindowsHiddenByQuickTrack { pluginWindowsHiddenByQuickTrack = false }' in op
assert op.index('focusOwner(ofPlugin: instanceID)') < op.index('pluginWindowsHiddenByQuickTrack = false')
assert 'pluginWindowsHiddenByQuickTrack = false' in extract('Model/Session+TrackWindows.swift','func takeTrackWindows(')
assert '@Published var pluginWindowsHiddenByQuickTrack = false' in source('Model/Session.swift')
assert 'pluginWindowsHiddenByQuickTrack' not in source('Model/ProjectRecall.swift')
assert 'pluginWindowsHiddenByQuickTrack' not in source('Model/TrackWindows.swift')
assert 'pluginWindowsHiddenByQuickTrack' not in source('Model/Session+PopUpWindows.swift')
assert 'session.togglePluginArea()' in source('UI/AltShell.swift')
assert 'case "Plug-in area (track quick access)": session.togglePluginArea()' in source('UI/Shortcuts.swift')
assert 'Shortcut(.transport, "Plug-in area (track quick access)", "b", label: "B")' in source('UI/Shortcuts.swift')
f=source('UI/FloatingPluginWindows.swift')
assert '.motion(.window, open: !session.pluginPopUpsHidden)' in f
assert f.index('if session.pluginPopUpsHidden') < f.index('let layout = session.pluginWindowLayout(in: size)')
assert '&& !pluginWindowsHiddenByQuickTrack' in source('UI/DockClearance.swift')
assert 'session.pluginWindowFullScreen && session.fullScreenPluginWindow != nil && !session.pluginPopUpsHidden' in source('UI/RootView.swift')
print('B plugin window source checks: shortcut routes, saved state, independent suppression, floating/fullscreen/clearance/focus gates passed')
PY
cat > "$work/harness.swift" <<'SWIFT'
import Foundation
enum FloatingWindowFrames {
    static var frames: [FloatingWindowID: CGRect] = [:]
}
final class Session {
    enum Dock: CaseIterable { case editor, plugins, mixer }
    enum Focus { case tracks, editor, mixer }
    var pluginAreaOpen = false {
        didSet { if pluginAreaOpen != oldValue { updateCompactDockFocus(.plugins, opened: pluginAreaOpen) } }
    }
    var editorOpen = false
    var mixerPaneOpen = false
    var compactDockLayoutActive = false
    var compactDockFocus: Dock?
    var focus: Focus = .tracks
    func setKeyFocus(_ x: Focus) { focus = x }
    var pluginWindowsHiddenByQuickTrack = false
    var popUpsHidden = false
    var pluginWindowsTucked = false
    var windowStack = WindowStack()
    var track: UUID?
    var windows = TrackWindows()
    var owners: [UUID: UUID] = [:]
    var shownPluginWindows: [UUID] { windows.shownPlugins(focus: track) { owners[$0] } }
    var floatingSequencerID: UUID? = nil, floatingRackID: UUID? = nil
    var expressionOpen = false, quickQuantizeOpen = false, stripSilenceOpen = false
    var bounceInPlaceOpen = false, modulationOpen = false, playSurfaceOpen = false
    func bringPluginWindowToFront(_ id: UUID) {
        guard windows.plugins.contains(id) else { return }
        windows.plugins.removeAll { $0 == id }; windows.plugins.append(id)
    }
    func openPluginWindow(_ id: UUID) {
        track = owners[id]; pluginWindowsHiddenByQuickTrack = false
        popUpsHidden = false; pluginWindowsTucked = false
        windows.plugins.removeAll { $0 == id }; windows.plugins.append(id)
    }
    func closePluginWindow(_ id: UUID) {
        windows.plugins.removeAll { $0 == id }; windows.pluginFrames[id] = nil
    }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0
func check(_ ok: Bool, _ name: String) { guard ok else { fatalError(name) }; passed += 1 }
let a = UUID(), b = UUID(), m = UUID(), au = UUID(), instrument = UUID(), closed = UUID()
let rect = CGRect(x: 40, y: 40, width: 600, height: 350)
for compact in [false,true] {
    for globalHidden in [false,true] {
        for tucked in [false,true] {
            for otherTrack in [false,true] {
                let s = Session()
                s.pluginAreaOpen = true
                s.compactDockLayoutActive = compact
                s.mixerPaneOpen = true
                s.track = a
                s.owners = [m:a,au:a,instrument:b,closed:a]
                s.windows.plugins = [m,au,instrument]
                s.windows.pluginFrames = [m:rect,au:rect.offsetBy(dx:25,dy:0),instrument:rect]
                s.popUpsHidden = globalHidden; s.pluginWindowsTucked = tucked
                s.playSurfaceOpen = true; s.floatingRackID = a; s.floatingSequencerID = a
                let saved = s.windows
                // In compact mode, B on another selected tab selects the plug-ins tab first.
                if compact {
                    s.selectCompactDock(.mixer)
                    s.togglePluginArea()
                    check(s.pluginAreaOpen && s.visibleCompactDock == .plugins, "compact B reveal")
                    check(!s.pluginWindowsHiddenByQuickTrack, "compact reveal doesn't hide")
                }
                s.togglePluginArea()
                check(!s.pluginAreaOpen && s.pluginPopUpsHidden, "B closes dock and plug-in layer")
                check(s.windows == saved && !s.pluginWindowShowing(m) && !s.pluginWindowShowing(au), "no close or frame mutation")
                check(s.mixerPaneOpen && s.playSurfaceOpen && s.floatingRackID == a && s.floatingSequencerID == a, "other windows unchanged")
                check(s.popUpsHidden == globalHidden && s.pluginWindowsTucked == tucked, "manual visibility independent")
                check(!s.shownFloatingWindows.contains(.plugins) && !s.pluginWindowsInFront, "hidden plug-ins cannot own keys")
                // A stale face frame must not cover the rack or own its touches while animating out.
                s.windowStack = WindowStack(); FloatingWindowFrames.frames = [.plugin(m):rect,.window(.rack):rect]
                s.pressFloatingWindow(at: CGPoint(x: 100,y: 100))
                check(globalHidden || s.windowStack.order.last == .rack, "hidden face cannot steal rack hit")
                if otherTrack { s.track = b }
                check(!s.pluginWindowShowing(otherTrack ? instrument : m), "track switch never defeats B suppression")
                s.togglePluginArea()
                check(s.pluginAreaOpen && !s.pluginWindowsHiddenByQuickTrack, "B restores dock")
                check(s.windows == saved && s.popUpsHidden == globalHidden && s.pluginWindowsTucked == tucked, "restore preserves every existing open state")
                check(s.pluginWindowShowing(otherTrack ? instrument : m) == (!globalHidden && !tucked), "only focused track and existing manual state determine restored faces")
                check(!s.pluginWindowShowing(otherTrack ? m : instrument) && !s.pluginWindowShowing(closed), "never open an unrelated or previously closed plug-in")
                s.togglePluginArea()
                let id = otherTrack ? instrument : m
                s.togglePluginWindow(id)
                check(!s.pluginAreaOpen && s.pluginWindowShowing(id), "explicit card open does not close B-hidden plug-in or open dock")
                s.togglePluginWindow(id)
                check(!s.windows.plugins.contains(id), "second card tap closes visible face normally")
                s.togglePluginArea()
                check(!s.pluginWindowShowing(id), "B cannot resurrect explicitly closed face")
            }
        }
    }
}
print("B plug-in window state: \(passed) passed")
SWIFT
"$swiftc" -swift-version 5 -O "$app/Model/TrackWindows.swift" "$app/Model/WindowStack.swift" "$work/harness.swift" "$work/actual.swift" "$work/main.swift" -o "$work/b-window"
"$work/b-window"
