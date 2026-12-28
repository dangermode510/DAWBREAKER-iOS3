"""Lift exactly the production Swift geometry, tool choice, snap and open-window bodies.
Only Session's unrelated collaborators are stubs; assertions run the actual logic.
"""
import pathlib, re, sys
app = pathlib.Path(sys.argv[1])
def source(path): return (app / path).read_text()
def top(path, prefix):
    s = source(path)
    m = re.search(r'^' + re.escape(prefix) + r'[^\n]*\n.*?^}', s, re.M | re.S)
    if not m: raise RuntimeError((path, prefix))
    return m.group(0)
def member(path, prefix):
    s = source(path)
    m = re.search(r'^    ' + re.escape(prefix) + r'[^\n]*\n.*?^    }', s, re.M | re.S)
    if not m: raise RuntimeError((path, prefix))
    return m.group(0)
def const(path, name):
    s=source(path); m=re.search(r'^    static let '+re.escape(name)+r'(?=[: =])[^\n]*$', s,re.M)
    if not m: raise RuntimeError((path,name))
    return m.group(0)
view = 'Editors/BeatSequencerView.swift'
grid = 'Model/BeatGrid.swift'
print('import Foundation')
print('enum BeatSequencer {')
for x in ['maxSteps','stepsPerBar']: print(const(grid,x))
print('}')
print('enum BeatSequencerView {')
for x in ['headerWidth','sideWidth','inspectorWidth','pad','chromeWidth','narrowChromeWidth']: print(const(view,x))
print(member(view,'static func inspectorFits'))
print('}')
print(top(grid,'struct BeatViewport:'))
print(top('Model/PluginWindowLayout.swift','enum WindowFrames'))
print(top('UI/BeatSequencerWindow.swift','enum BeatWindowGeometry'))
print(top('Model/Regions.swift','enum EditTool:'))
print(top('Model/Regions.swift','enum ToolWindow'))
print(top('UI/RootView.swift','enum ToolPieGeometry'))
print(top('Model/Snap.swift','enum ZoomGrid'))
print(top('Model/Snap.swift','enum SnapValue:'))
print('''
private enum FloatingKind { case sequencer }
private struct TestTrack { var sequencer: Bool? }
private struct TestProject {
    var tracks: [UUID: TestTrack] = [:]
    var lanes: [UUID: UUID] = [:]
    func track(_ id: UUID) -> TestTrack? { tracks[id] }
    func sequencerMainID(for id: UUID) -> UUID? { lanes[id] ?? (tracks[id]?.sequencer != nil ? id : nil) }
}
private struct TestTrackWindows {
    var sequencers: Set<UUID> = []
    var sequencerFrames: [UUID: CGRect] = [:]
}
private struct TestStepState {
    var rotations: [UUID: Int] = [:]
    var inspectorShown = false
}
final class Session {
    fileprivate var project = TestProject()
    fileprivate var trackWindows = TestTrackWindows()
    fileprivate var stepSeq = TestStepState()
    var windowTrackID: UUID? = nil
    var popUpsHidden = true
    var raised = false
    var focusChanges = 0
    func add(_ main: UUID, lane: UUID) { project.tracks[main] = TestTrack(sequencer: true); project.lanes[lane] = main }
    func seed(_ id: UUID, frame: CGRect) { trackWindows.sequencerFrames[id] = frame }
    func setInspector(_ shown: Bool, rotation: Int, lane: UUID) { stepSeq.inspectorShown = shown; stepSeq.rotations[lane] = rotation }
    var inspector: Bool { stepSeq.inspectorShown }
    var rotations: [UUID: Int] { stepSeq.rotations }
    func isOpen(_ id: UUID) -> Bool { trackWindows.sequencers.contains(id) }
    func close(_ id: UUID) { trackWindows.sequencers.remove(id) }
    func focusForWindow(_ id: UUID) { windowTrackID = id; focusChanges += 1 }
    func sequencerWindowFrame(_ id: UUID) -> CGRect? { trackWindows.sequencerFrames[id] }
    fileprivate func raiseFloatingWindow(_ kind: FloatingKind) { raised = true }
''')
print(member('Model/Session+BeatSequencer.swift','func openSequencerWindow'))
print(member('Model/Session+Tools.swift','struct ToolBubble:'))
print('}')
