// R CURSOR: the Intelligent Cursor's rules and shapes (tools/cursor/check.sh).
import Foundation

var passed = 0
var failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }

// MARK: Clips

/// The clip drag's rule before the Intelligent Cursor (UI/TracksRegionView.swift, 2026-11-17),
/// plus clip gain (2026-11-18): the Clip Gain tool and the badge at an audio clip's bottom-left
/// act the same for a finger and a pointer, switching on or off.
func oldClip(x: Double, y: Double, w: Double, h: Double, fadeIn: Double, fadeOut: Double,
             tool: EditTool, trackTool: TrackTool, audio: Bool, option: Bool, copy: Bool) -> ClipAction {
    if tool == .scissors || trackTool == .split { return .scissors }
    switch tool {
    case .marquee: return .marquee
    case .fade where audio: return x < w / 2 ? .fadeIn : .fadeOut
    case .gain where audio: return .gain
    default:
        if trackTool == .loop { return .loop }
        let stretch = option || trackTool == .stretch
        if !stretch, audio,
           ClipGainBadge.contains(x: x, y: y, width: w, height: h, fadeInWidth: fadeIn, fadeOutWidth: fadeOut, held: false) { return .gain }
        switch RegionEdge.hit(x: x, width: w) {
        case .start: return stretch ? .stretchLeft : .trimLeft
        case .end: return stretch ? .stretchRight : .trimRight
        case .middle: return copy ? .copy : .move
        }
    }
}

let widths: [Double] = [6, 30, 47, 96, 240, 1_800]
let heights: [Double] = [24, 60, 120]
var oldSame = 0, fingerSame = 0
for tool in EditTool.allCases {
    for tt in TrackTool.allCases {
        for audio in [false, true] {
            for option in [false, true] {
                for copy in [false, true] {
                    for w in widths {
                        for h in heights {
                            for xs in stride(from: 0.0, through: 1.0, by: 0.0625) {
                                for ys in [0.0, 0.08, 0.2, 0.5, 0.95] {
                                    let x = xs * w, y = ys * h
                                    let old = oldClip(x: x, y: y, w: w, h: h, fadeIn: w * 0.2, fadeOut: w * 0.3,
                                                      tool: tool, trackTool: tt, audio: audio, option: option, copy: copy)
                                    var c = ClipPointerContext(tool: tool, trackTool: tt, isAudio: audio, optionHeld: option, copyHeld: copy,
                                                               contextual: false, fadeInWidth: w * 0.2, fadeOutWidth: w * 0.3)
                                    // Contextual Tool Switching off: exactly the old actions.
                                    if ClipPointerRule.action(x: x, y: y, width: w, height: h, c, pointer: true) == old { oldSame += 1 }
                                    else { check(false, "R CURSOR CLIP: switching off changed \(tool) \(tt) audio \(audio) x \(x)/\(w) y \(y)") }
                                    // A finger or Pencil keeps the old actions even with switching on.
                                    c.contextual = true
                                    if ClipPointerRule.action(x: x, y: y, width: w, height: h, c, pointer: false) == old { fingerSame += 1 }
                                    else { check(false, "R CURSOR CLIP: a finger got a new action on \(tool) x \(x)/\(w) y \(y)") }
                                    // With switching on, only a pointer on an audio clip's bottom band can differ,
                                    // and then only into a fade (no clip meets this one: no crossfade band).
                                    let now = ClipPointerRule.action(x: x, y: y, width: w, height: h, c, pointer: true)
                                    if now != old {
                                        check(audio && y >= h - ClipPointerRule.fadeBandHeight(h) && (now == .fadeIn || now == .fadeOut),
                                              "R CURSOR CLIP: \(tool) \(tt) x \(x)/\(w) y \(y) became \(now) (was \(old))")
                                    }
                                    // The shape shown is the action taken: a press reading the zone shown (sticky)
                                    // at the same spot takes that action.
                                    check(ClipPointerRule.action(x: x, y: y, width: w, height: h, c, pointer: true, sticky: now) == now,
                                          "R CURSOR CLIP: the press at the hovered spot disagreed with the pointer (\(now)) at x \(x)/\(w)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
check(oldSame > 0 && fingerSame > 0, "R CURSOR CLIP: nothing checked")
print("clips: \(oldSame) spots with switching off, \(fingerSame) by finger, all as before")

// Zones on one audio clip (240 × 80 pt, Pointer tool, switching on).
let audio = ClipPointerContext(tool: .pointer, isAudio: true, contextual: true)
func act(_ x: Double, _ y: Double, _ c: ClipPointerContext = audio, sticky: ClipAction? = nil) -> ClipAction {
    ClipPointerRule.action(x: x, y: y, width: 240, height: 80, c, pointer: true, sticky: sticky)
}
check(act(4, 76) == .fadeIn, "R CURSOR CLIP: the lower-left corner pulls the fade-in")
check(act(236, 76) == .fadeOut, "R CURSOR CLIP: the lower-right corner pulls the fade-out")
check(act(4, 4) == .trimLeft && act(236, 4) == .trimRight, "R CURSOR CLIP: with no clip meeting it, the top corners trim")
// Crossfades: the top corners where another audio clip meets this one; the bottom ones stay fades.
var joined = audio; joined.crossfadeLeft = true; joined.crossfadeRight = true
check(act(4, 4, joined) == .crossfadeIn && act(236, 4, joined) == .crossfadeOut, "R CURSOR CLIP: the upper corners at a join pull the crossfade")
check(act(4, 76, joined) == .fadeIn && act(236, 76, joined) == .fadeOut, "R CURSOR CLIP: the lower corners at a join still pull the fades")
var leftOnly = audio; leftOnly.crossfadeLeft = true
check(act(4, 4, leftOnly) == .crossfadeIn && act(236, 4, leftOnly) == .trimRight, "R CURSOR CLIP: only the joined side has a crossfade corner")
check(act(4, 40, joined) == .trimLeft && act(120, 4, joined) == .move, "R CURSOR CLIP: between the bands, the edges trim and the middle moves")
check(ClipAction.crossfadeIn.cursor == .crossfade && ClipAction.fadeIn.cursor == .fadeIn, "R CURSOR CLIP: crossfade and fade shapes differ")
for ctx in [joined, leftOnly] {
    for x in stride(from: 0.0, through: 240, by: 1) { for y in stride(from: 0.0, through: 80, by: 1) {
        let now = act(x, y, ctx)
        check(act(x, y, ctx, sticky: now) == now, "R CURSOR CLIP: at a join the press disagreed with the pointer (\(now)) at \(x), \(y)")
    } }
}
let topBand = ClipPointerRule.fadeBandHeight(80)
check(act(4, topBand + 2, joined) == .trimLeft && act(4, topBand + 2, joined, sticky: .crossfadeIn) == .crossfadeIn
      && act(4, topBand + 4, joined, sticky: .crossfadeIn) == .trimLeft, "R CURSOR CLIP: the crossfade band holds 3 pt once shown")
check(act(4, 40) == .trimLeft, "R CURSOR CLIP: the left edge below the corner trims the start")
check(act(236, 40) == .trimRight, "R CURSOR CLIP: the right edge below the corner trims the end")
check(act(120, 40) == .move && act(120, 4) == .move, "R CURSOR CLIP: the middle moves")
var copyCtx = audio; copyCtx.copyHeld = true
check(act(120, 40, copyCtx) == .copy, "R CURSOR CLIP: Shift in the middle copies")
var optCtx = audio; optCtx.optionHeld = true; optCtx.copyHeld = true
check(act(4, 4, optCtx) == .stretchLeft && act(236, 40, optCtx) == .stretchRight,
      "R CURSOR CLIP: ⌥ on an edge stretches (the stretch beats the fade corner)")
var faded = audio; faded.fadeInWidth = 60; faded.fadeOutWidth = 50
check(act(64, 74, faded) == .fadeIn && act(186, 74, faded) == .fadeOut, "R CURSOR CLIP: a drawn fade's end catches its handle")
check(act(64, 40, faded) == .move && act(64, 6, faded) == .move, "R CURSOR CLIP: off the bottom band a fade's end is the clip's body")
var midi = audio; midi.isAudio = false
check(act(4, 76, midi) == .trimLeft, "R CURSOR CLIP: MIDI clips have no fade handles")
// Priority: handle before boundary before body.
check(act(10, 77) == .fadeIn && act(10, 50) == .trimLeft && act(30, 50) == .move, "R CURSOR CLIP: handle > boundary > body")
// Clip gain: the badge sits bottom-left, right of the start grabber and of the fade-in handle,
// and is pressed by pointer and finger alike; the Clip Gain tool takes the whole audio clip.
let zb = RegionEdge.zone(width: 240)
check(act(zb + 10, 72) == .gain && act(zb + 10, 40) == .move && act(4, 72) == .fadeIn,
      "R CURSOR CLIP: the badge sits between the fade corner and the body")
check(ClipPointerRule.action(x: zb + 10, y: 72, width: 240, height: 80, audio, pointer: false) == .gain,
      "R CURSOR CLIP: a finger presses the badge too")
check(act(zb + 10, 72, midi) == .move, "R CURSOR CLIP: MIDI clips have no badge")
check(act(zb + 10, 72, faded) == .move && act(75, 72, faded) == .gain && act(64, 74, faded) == .fadeIn,
      "R CURSOR CLIP: a long fade-in pushes the badge right of its handle")
check(act(zb + 10, 72, optCtx) != .gain, "R CURSOR CLIP: ⌥ (stretch) never presses the badge")
check(ClipPointerRule.action(x: zb + 10, y: 22, width: 240, height: 24, audio, pointer: true) != .gain, "R CURSOR CLIP: no badge on a short clip")
var gainTool = audio; gainTool.tool = .gain
var midiGain = midi; midiGain.tool = .gain
check(act(120, 40, gainTool) == .gain && act(4, 40, gainTool) == .gain && act(120, 40, midiGain) == .move,
      "R CURSOR CLIP: the Clip Gain tool takes the whole audio clip, and leaves MIDI clips alone")
check(ClipAction.gain.cursor == .clipGain && CursorKind(tool: .gain) == .clipGain, "R CURSOR CLIP: clip gain shows the clip gain pointer")
// Badge and handles never overlap at any width or fade length (no spot is both).
for w in stride(from: 24.0, through: 600, by: 7) { for fi in stride(from: 0.0, through: w / 2, by: 5) {
    if let f = ClipGainBadge.frame(width: w, height: 80, fadeInWidth: fi, fadeOutWidth: 0) {
        var c = audio; c.fadeInWidth = fi
        check(ClipPointerRule.fadeHandle(x: f.x, y: f.y + f.height - 1, width: w, height: 80, c, top: false, sticky: nil) == nil
              && f.x >= RegionEdge.zone(width: w) && f.x + f.width <= w - RegionEdge.zone(width: w),
              "R CURSOR CLIP: the badge overlaps a handle or an edge at width \(w) fade \(fi)")
    }
} }
// No flicker at a border: the zone shown holds 3 pt past its edge; without it the border is exact.
let z = RegionEdge.zone(width: 240)
check(act(z + 2, 40) == .move && act(z + 2, 40, sticky: .trimLeft) == .trimLeft && act(z + 4, 40, sticky: .trimLeft) == .move,
      "R CURSOR CLIP: the trim zone holds 3 pt past its border once shown, then lets go")
let band = ClipPointerRule.fadeBandHeight(80)
check(act(4, 80 - band - 2) == .trimLeft && act(4, 80 - band - 2, sticky: .fadeIn) == .fadeIn && act(4, 80 - band - 4, sticky: .fadeIn) == .trimLeft,
      "R CURSOR CLIP: the fade band holds 3 pt once shown")
// Zoomed far out: a tiny clip still has a body to move, and no fade corners under 24 pt.
check(ClipPointerRule.action(x: 3, y: 78, width: 20, height: 80, audio, pointer: true) == .trimLeft, "R CURSOR CLIP: no fade corner on a clip under 24 pt")
check(ClipPointerRule.action(x: 10, y: 40, width: 20, height: 80, audio, pointer: true) == .move, "R CURSOR CLIP: a short clip still moves from its middle")
// Zoomed far in: the zones stay their size in points.
check(ClipPointerRule.action(x: 30, y: 40, width: 50_000, height: 80, audio, pointer: true) == .move
      && ClipPointerRule.action(x: 20, y: 40, width: 50_000, height: 80, audio, pointer: true) == .trimLeft,
      "R CURSOR CLIP: zoomed in, the trim zone stays 24 pt")
// Tools win over zones.
var scissors = audio; scissors.tool = .scissors
check(act(4, 4, scissors) == .scissors, "R CURSOR CLIP: Scissors cuts anywhere")
var fadeTool = audio; fadeTool.tool = .fade
check(act(50, 40, fadeTool) == .fadeIn && act(200, 40, fadeTool) == .fadeOut, "R CURSOR CLIP: the Fade tool fades by half")
check(ClipAction.stretchLeft.cursor == .stretch && ClipAction.scissors.cursor == .razor && ClipAction.trimLeft.cursor == .trimLeft
      && ClipAction.fadeOut.cursor == .fadeOut && ClipAction.move.cursor == .move, "R CURSOR CLIP: action shapes")

// MARK: Piano roll

/// The grid's press before the Intelligent Cursor (Editors/RollNoteGrid.swift, 2026-11-17).
func oldRoll(_ tool: EditTool, _ note: RollNotePart?) -> RollPointerAction {
    if tool == .stamp { return .stamp }
    if tool == .paint { return .paint }
    if tool == .marquee { return .marquee }
    if let n = note {
        if tool == .scissors { return .cut }
        if n == .tail { return .resizeEnd }
        if n == .head { return .trimStart }
        return .move
    }
    if tool == .pencil { return .draw }
    return .lasso
}
for tool in EditTool.allCases {
    for note in [nil, RollNotePart.head, .body, .tail] {
        check(RollPointerRule.action(tool: tool, note: note) == oldRoll(tool, note), "R CURSOR ROLL: \(tool) on \(String(describing: note)) changed")
    }
}
check(RollPointerRule.cursor(.draw, copyHeld: false) == .pencil, "R CURSOR ROLL: empty grid with the Pencil shows the pencil")
check(RollPointerRule.cursor(.move, copyHeld: false) == .moveNote && RollPointerRule.cursor(.move, copyHeld: true) == .copy,
      "R CURSOR ROLL: a note's body shows move (copy with Shift)")
check(RollPointerRule.cursor(.resizeEnd, copyHeld: false) == .resizeNote && RollPointerRule.cursor(.trimStart, copyHeld: false) == .resizeNote,
      "R CURSOR ROLL: a note's ends show the resize pointer")
check(RollPointerRule.cursor(.lasso, copyHeld: false) == .select, "R CURSOR ROLL: drag-select keeps the system pointer")
check(RollPointerRule.cursor(.cut, copyHeld: false) == .razor, "R CURSOR ROLL: Scissors on a note shows the razor")

// MARK: Automation

check(AutomationPointerRule.action(onPoint: true, onHandle: true, pencil: true) == .point, "R CURSOR AUTOMATION: a point comes first")
check(AutomationPointerRule.action(onPoint: false, onHandle: true, pencil: true) == .bend, "R CURSOR AUTOMATION: then a curve handle")
check(AutomationPointerRule.action(onPoint: false, onHandle: false, pencil: true) == .draw
      && AutomationPointerRule.action(onPoint: false, onHandle: false, pencil: false) == .select, "R CURSOR AUTOMATION: then the tool")
check(AutomationPointerRule.cursor(.draw, copyHeld: false) == .automationPencil && AutomationPointerRule.cursor(.point, copyHeld: false) == .grab
      && AutomationPointerRule.cursor(.bend, copyHeld: false) == .resizeV, "R CURSOR AUTOMATION: shapes")

// MARK: Audio editor

for tool in AudioEditorTool.allCases {
    for edge in [nil, RegionEdge.start, .middle, .end] {
        let k = AudioEditorPointerRule.cursor(selectMode: false, tool: tool, edge: edge, leftHalf: true, copyHeld: false)
        if tool == .split { check(k == .razor, "R CURSOR AUDIO EDITOR: Split shows the razor everywhere"); continue }
        guard let edge else { check(k == .select, "R CURSOR AUDIO EDITOR: empty lane drag-selects"); continue }
        switch tool {
        case .trim:
            check(k == (edge == .start ? .trimLeft : edge == .end ? .trimRight : .move), "R CURSOR AUDIO EDITOR: Trim zones")
        case .fade: check(k == .fadeIn, "R CURSOR AUDIO EDITOR: Fade in the left half")
        case .loop: check(k == .loop, "R CURSOR AUDIO EDITOR: Loop")
        case .stretch: check(k == .stretch, "R CURSOR AUDIO EDITOR: Stretch")
        case .copy: check(k == .copy, "R CURSOR AUDIO EDITOR: Copy")
        case .split: break
        }
    }
}
check(AudioEditorPointerRule.cursor(selectMode: true, tool: .trim, edge: .middle, leftHalf: false, copyHeld: false) == .marquee,
      "R CURSOR AUDIO EDITOR: Select mode shows the crosshair")

// MARK: Picking and holding

let win = UUID()
var claims: [String: CursorClaim] = [
    "lane": CursorClaim(kind: .automationPencil, level: CursorLevel.surface),
    "clipA": CursorClaim(kind: .trimRight, level: CursorLevel.object, order: 4),
    "clipB": CursorClaim(kind: .move, level: CursorLevel.object, order: 8),
]
check(CursorPick.choose(claims, covering: []) == .move, "R CURSOR PICK: the clip drawn on top (later start) wins over the one under it")
claims["knob"] = CursorClaim(kind: .rotary, level: CursorLevel.control, layer: win)
check(CursorPick.choose(claims, covering: [win]) == .rotary, "R CURSOR PICK: inside a floating window only its own controls answer")
claims["knob"] = nil
check(CursorPick.choose(claims, covering: [win]) == nil, "R CURSOR PICK: the arrangement under a floating window never shows through")
// The same claims in any order give the same answer.
let tie: [(String, CursorClaim)] = [("a", CursorClaim(kind: .fader, level: 4)), ("b", CursorClaim(kind: .pan, level: 4)), ("c", CursorClaim(kind: .rotary, level: 4))]
var answers = Set<CursorKind>()
for perm in [[0, 1, 2], [2, 1, 0], [1, 2, 0], [0, 2, 1]] {
    var d: [String: CursorClaim] = [:]
    for i in perm { d[tie[i].0] = tie[i].1 }
    if let k = CursorPick.choose(d, covering: []) { answers.insert(k) }
}
check(answers.count == 1, "R CURSOR PICK: ties must not depend on the order claims came in")
var latch = CursorLatch()
latch.press(showing: .move)
check(latch.held == .grabbing, "R CURSOR LATCH: pressing on a move shows the closed hand")
latch.press(showing: .trimLeft)
check(latch.held == .grabbing, "R CURSOR LATCH: the shape holds until release, whatever it passes")
latch.release()
check(!latch.isHeld, "R CURSOR LATCH: letting go frees the shape")
latch.press(showing: .rotary)
check(latch.held == .rotary, "R CURSOR LATCH: a knob keeps its pointer while it turns")
check(CursorOptions(enabled: false, contextual: true).contextualActive == false, "R CURSOR OPTIONS: no contextual zones while the cursor is off")
check(ControlCursor.knob(named: "Pan") == .pan && ControlCursor.knob(named: "Volume") == .rotary && ControlCursor.knob(named: nil) == .rotary,
      "R CURSOR CONTROLS: pan knobs show the pan pointer")
for t in EditTool.allCases {
    check((CursorKind(tool: t) == nil) == (t == .pointer), "R CURSOR: \(t) must have a shape (the Pointer keeps the system pointer)")
}

// MARK: Shapes

for k in CursorKind.allCases {
    let std = CursorGlyphs.polygons(k, style: .standard)
    if k == .select { check(std.isEmpty, "R CURSOR SHAPE: select is the system pointer"); continue }
    check(!std.isEmpty, "R CURSOR SHAPE: \(k) has no shape")
    check(std.allSatisfy { $0.count >= 3 && CursorGlyphs.signedArea(CursorGlyphs.clockwise($0)) > 0 }, "R CURSOR SHAPE: \(k) has a piece that won't fill")
    let b = CursorGlyphs.bounds(std)
    check(b.width <= 30 && b.height <= 30, "R CURSOR SHAPE: \(k) is \(Int(b.width)) × \(Int(b.height)) pt, over 30")
    check(b.insetBy(dx: -1, dy: -1).contains(CGPoint.zero), "R CURSOR SHAPE: \(k)'s hot spot is outside its shape")
    let pre = CursorGlyphs.bounds(CursorGlyphs.polygons(k, style: .precision))
    check(pre.width < b.width && pre.height < b.height, "R CURSOR SHAPE: Precision \(k) must be smaller than Standard")
}

// MARK: Cost (UI thread, per hover event)

let t0 = Date()
var sink = 0
for i in 0..<1_000_000 {
    let x = Double(i % 997) * 0.25
    sink &+= ClipPointerRule.action(x: x, y: Double(i % 61), width: 240, height: 80, faded, pointer: true, sticky: i & 1 == 0 ? .trimLeft : nil) == .move ? 1 : 0
}
let us = Date().timeIntervalSince(t0) * 1_000_000 / 1_000_000
var many: [String: CursorClaim] = [:]
for i in 0..<64 { many["c\(i)"] = CursorClaim(kind: .move, level: i % 5, order: Double(i)) }
let t1 = Date()
for _ in 0..<100_000 { if CursorPick.choose(many, covering: []) == .select { sink &+= 1 } }
let pickUs = Date().timeIntervalSince(t1) * 1_000_000 / 100_000
print(String(format: "cursor CPU: clip zone %.3f µs, pick among 64 claims %.3f µs per hover event (a 120 Hz frame is 8,333 µs) [%d]", us, pickUs, sink % 3))
check(us < 2 && pickUs < 50, "R CURSOR CPU: hover work too slow")

print("cursor: \(passed) passed, \(failed.count) failed")
for f in failed.prefix(25) { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
