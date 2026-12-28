// R CURSOR: the Intelligent Cursor's rules and shapes (tools/cursor/check.sh).
import Foundation

var passed = 0
var failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }

// MARK: Clips

/// The clip drag's rule before the Intelligent Cursor (UI/TracksRegionView.swift, 2026-11-17),
/// plus the Clip Gain tool (2026-11-18), the same for a finger and a pointer, switching on or off.
func oldClip(x: Double, w: Double, tool: EditTool, trackTool: TrackTool, audio: Bool, option: Bool, copy: Bool) -> ClipAction {
    if tool == .eraser { return .erase }
    if tool == .scissors || trackTool == .split { return .scissors }
    switch tool {
    case .marquee: return .marquee
    case .fade where audio: return x < w / 2 ? .fadeIn : .fadeOut
    case .gain where audio: return .gain
    default:
        if trackTool == .loop { return .loop }
        let stretch = option || trackTool == .stretch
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
                                    let old = oldClip(x: x, w: w, tool: tool, trackTool: tt, audio: audio, option: option, copy: copy)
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
// A fade dragged past the clip's middle, or all the way across: its dot is drawn at the fade's
// real end and a press on the dot grabs that fade again, every width from edge to edge.
var longFades = 0
for step in 0...240 {
    let fw = Double(step)
    var fin = audio; fin.fadeInWidth = fw
    let inDot = ClipPointerRule.handleCentre(fadeWidth: fw, width: 240, atStart: true)
    check(fw < 7 || abs(inDot - min(fw, 240 - 7)) < 1e-9, "R CURSOR FADE DOT: the fade-in dot must sit at the fade's end (\(fw) pt, drawn at \(inDot))")
    check(act(inDot, 74, fin) == .fadeIn, "R CURSOR FADE DOT: a press on the fade-in dot at \(fw) pt must grab the fade-in, got \(act(inDot, 74, fin))")
    var fout = audio; fout.fadeOutWidth = fw
    let outDot = ClipPointerRule.handleCentre(fadeWidth: fw, width: 240, atStart: false)
    check(fw < 7 || abs(outDot - max(240 - fw, 7)) < 1e-9, "R CURSOR FADE DOT: the fade-out dot must sit at the fade's end (\(fw) pt, drawn at \(outDot))")
    check(act(outDot, 74, fout) == .fadeOut, "R CURSOR FADE DOT: a press on the fade-out dot at \(fw) pt must grab the fade-out, got \(act(outDot, 74, fout))")
    if fw > 120 { longFades += 1 }
}
check(longFades > 100, "R CURSOR FADE DOT: fades past the middle not checked")
print("fade dots: drawn and grabbed at every fade length 0…240 pt on a 240 pt clip")
var midi = audio; midi.isAudio = false
check(act(4, 76, midi) == .trimLeft, "R CURSOR CLIP: MIDI clips have no fade handles")
// Priority: handle before boundary before body.
check(act(10, 77) == .fadeIn && act(10, 50) == .trimLeft && act(30, 50) == .move, "R CURSOR CLIP: handle > boundary > body")
// Clip gain: the Clip Gain tool takes the whole audio clip (its slider sits outside the clip);
// MIDI clips keep their moves; without the tool nothing on a clip sets the gain.
var gainTool = audio; gainTool.tool = .gain
var midiGain = midi; midiGain.tool = .gain
check(act(120, 40, gainTool) == .gain && act(4, 40, gainTool) == .gain && act(120, 40, midiGain) == .move,
      "R CURSOR CLIP: the Clip Gain tool takes the whole audio clip, and leaves MIDI clips alone")
check(!(0..<240).contains { act(Double($0), 72) == .gain }, "R CURSOR CLIP: no gain zone on a clip without the Clip Gain tool")
check(ClipAction.gain.cursor == .clipGain && CursorKind(tool: .gain) == .clipGain, "R CURSOR CLIP: clip gain shows the clip gain pointer")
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
    if tool == .eraser { return .erase }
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
        if tool == .eraser { check(k == .eraser, "R ERASER: audio cursor on empty lane and clips"); continue }
        if tool == .split { check(k == .razor, "R CURSOR AUDIO EDITOR: Split shows the razor everywhere"); continue }
        guard let edge else { check(k == .select, "R CURSOR AUDIO EDITOR: empty lane drag-selects"); continue }
        switch tool {
        case .trim:
            check(k == (edge == .start ? .trimLeft : edge == .end ? .trimRight : .move), "R CURSOR AUDIO EDITOR: Trim zones")
        case .fade: check(k == .fadeIn, "R CURSOR AUDIO EDITOR: Fade in the left half")
        case .loop: check(k == .loop, "R CURSOR AUDIO EDITOR: Loop")
        case .stretch: check(k == .stretch, "R CURSOR AUDIO EDITOR: Stretch")
        case .copy: check(k == .copy, "R CURSOR AUDIO EDITOR: Copy")
        case .gain: check(k == .clipGain, "R CURSOR AUDIO EDITOR: Clip Gain")
        case .split, .eraser: break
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
check(latch.hovered(pressed: true) == false && latch.isHeld, "R CURSOR LATCH: no pointer move frees a press still down")
check(latch.hovered(pressed: false) && !latch.isHeld, "R CURSOR LATCH: a press whose lift went unseen lets go on the next pointer move")
check(latch.hovered(pressed: false) == false, "R CURSOR LATCH: nothing held, a pointer move changes nothing")

// A live view (a clip) that stops reporting while the pointer moves on loses its claim: the
// stuck trim shape over empty space after a drag that ended off the clip.
typealias Fresh = CursorFreshness
let stamp = Fresh.Stamp(serial: 10, x: 100, y: 100)
check(!Fresh.isStale(stamp, serial: 12, x: 300, y: 300), "R CURSOR FRESH: a claim keeps a few moves of slack (its view's hover may come after the window's)")
check(!Fresh.isStale(stamp, serial: 40, x: 103, y: 104), "R CURSOR FRESH: a pointer resting on the view keeps its claim")
check(Fresh.isStale(stamp, serial: 10 + Fresh.moves, x: 100, y: 100 + Fresh.distance), "R CURSOR FRESH: the pointer moved on and the view said nothing: the claim goes")
check(Fresh.isStale(Fresh.Stamp(serial: 0, x: nil, y: nil), serial: Fresh.moves, x: 0, y: 0), "R CURSOR FRESH: a claim made before the pointer was seen goes once the pointer moves on")
// The scenario: hover over a clip's left edge (trimLeft), click, drag off the clip, let go
// over empty lanes, keep moving. The window sees the moves; the clip never reports again.
do {
    var claims: [String: CursorClaim] = ["clip.a": CursorClaim(kind: .trimLeft, level: CursorLevel.object)]
    var stamps: [String: Fresh.Stamp] = ["clip.a": Fresh.Stamp(serial: 3, x: 400, y: 330)]
    var held = CursorLatch()
    held.press(showing: .trimLeft)
    held.release()
    var serial = 3
    var shown: CursorKind? = CursorPick.choose(claims, covering: [])
    check(shown == .trimLeft, "R CURSOR FRESH: just let go, the clip's claim is still there (the stale state)")
    for step in 1...20 {
        serial += 1
        let x = 400.0, y = 330.0 + Double(step) * 30
        for (k, s) in stamps where Fresh.isStale(s, serial: serial, x: x, y: y) { stamps[k] = nil; claims[k] = nil }
        shown = held.held ?? CursorPick.choose(claims, covering: [])
    }
    check(shown == nil, "R CURSOR FRESH: moving away over empty lanes shows the tool / system pointer, never a stuck trim")
}
check(CursorOptions(contextual: false).contextualActive == false && CursorOptions().contextualActive, "R CURSOR OPTIONS: fade corners follow Contextual Tool Switching")
check(CursorOptions().mode == .intelligent, "R CURSOR: intelligent shapes are the default")
check(MixerCursorRule.shown(claim: CursorClaim(kind: .fader, level: CursorLevel.control), held: nil) == .fader
      && MixerCursorRule.shown(claim: CursorClaim(kind: .rotary, level: CursorLevel.control), held: nil) == .rotary
      && MixerCursorRule.shown(claim: CursorClaim(kind: .trimLeft, level: CursorLevel.object), held: nil) == nil
      && MixerCursorRule.shown(claim: CursorClaim(kind: .fader, level: CursorLevel.control), held: .fader) == .fader,
      "R CURSOR: mixer faders and knobs show their shapes without editor tool bleed")

// MARK: Fixed shapes (R CURSOR FIXED): one shape per job, nothing morphs over clips or notes

do {
    let clipEdge = CursorClaim(kind: .trimLeft, level: CursorLevel.object)
    let fadeDot = CursorClaim(kind: .fadeIn, level: CursorLevel.object)
    let note = CursorClaim(kind: .moveNote, level: CursorLevel.surface)
    let empty = CursorClaim(kind: .select, level: CursorLevel.surface)
    let knob = CursorClaim(kind: .rotary, level: CursorLevel.control)
    let fader = CursorClaim(kind: .fader, level: CursorLevel.control)
    let border = CursorClaim(kind: .resizeH, level: CursorLevel.border)
    let corner = CursorClaim(kind: .windowResize, level: CursorLevel.window)
    for t in EditTool.allCases {
        let toolShape = CursorKind(tool: t)
        for c in [clipEdge, fadeDot, note, empty] {
            check(FixedCursorRule.shown(claim: c, tool: t, resizeHandle: false) == toolShape,
                  "R CURSOR FIXED: hovering \(c.kind) with \(t) must show the tool's own shape")
        }
        check(FixedCursorRule.shown(claim: nil, tool: t, resizeHandle: false) == toolShape, "R CURSOR FIXED: \(t) over empty space")
        for c in [knob, fader, border, corner] {
            check(FixedCursorRule.shown(claim: c, tool: t, resizeHandle: false) == c.kind, "R CURSOR FIXED: \(c.kind) keeps its shape with \(t)")
        }
        check(FixedCursorRule.shown(claim: note, tool: t, resizeHandle: true) == .resizeH, "R CURSOR FIXED: a loop point shows |↔| with \(t)")
        check(FixedCursorRule.pressed(claim: clipEdge, tool: t, resizeHandle: false) == .trimLeft, "R CURSOR FIXED: a trim press shows trim with \(t)")
        check(FixedCursorRule.pressed(claim: fadeDot, tool: t, resizeHandle: false) == .fadeIn, "R CURSOR FIXED: a fade dot press shows the fade with \(t)")
        check(FixedCursorRule.pressed(claim: note, tool: t, resizeHandle: false) == .grabbing, "R CURSOR FIXED: moving a note shows the closed hand")
        check(FixedCursorRule.pressed(claim: empty, tool: t, resizeHandle: false) == toolShape ?? .select, "R CURSOR FIXED: a press on empty space shows \(t)")
        check(FixedCursorRule.pressed(claim: knob, tool: t, resizeHandle: false) == .rotary, "R CURSOR FIXED: turning a knob shows the knob")
    }
    check(FixedCursorRule.shown(claim: nil, tool: nil, resizeHandle: false) == nil, "R CURSOR FIXED: outside an editor the system arrow")
    for k in CursorKind.allCases {
        check(FixedCursorRule.isControl(k) == [.rotary, .fader, .pan, .parameter].contains(k), "R CURSOR FIXED: \(k) control set")
    }
    var latch = CursorLatch()
    latch.press(showing: .select)
    latch.grab(.fader)
    check(latch.held == .fader, "R CURSOR FIXED: a fader drag in the mixer shows the fader until let go")
    latch.release()
    check(latch.held == nil, "R CURSOR FIXED: letting go of the fader shows the arrow again")
}
check(ControlCursor.knob(named: "Pan") == .pan && ControlCursor.knob(named: "Volume") == .rotary && ControlCursor.knob(named: nil) == .rotary,
      "R CURSOR CONTROLS: pan knobs show the pan pointer")
for t in EditTool.allCases {
    check((CursorKind(tool: t) == nil) == (t == .pointer), "R CURSOR: \(t) must have a shape (the Pointer keeps the system pointer)")
}

// MARK: ⌘ held: the secondary tool (MomentaryToolRule)

for main in EditTool.allCases {
    for second in EditTool.allCases {
        let t = MomentaryToolRule.tool(main: main, secondary: second, cmdHeld: true)
        check(MomentaryToolRule.tool(main: main, secondary: second, cmdHeld: false) == main,
              "R TOOLS CMD: ⌘ up must leave the main tool \(main)")
        check(t == second,
              "R TOOLS CMD: ⌘ held with \(main) on must ALWAYS give the selected secondary \(second), got \(t)")
    }
}
// Slicing in the audio editor: whatever tool-row key is on, ⌘ gives the Scissors (Split).
for a in AudioEditorTool.allCases where a != .split {
    let t = MomentaryToolRule.tool(main: a.editTool, secondary: .scissors, cmdHeld: true)
    check(t == .scissors && AudioEditorTool(t) == .split && AudioEditorPointerRule.cursor(selectMode: false, tool: .split, edge: .middle, leftHalf: true, copyHeld: false) == .razor,
          "R TOOLS CMD: ⌘ with the audio editor's \(a.rawValue) key on must slice")
}
check(MomentaryToolRule.tool(main: .marquee, secondary: .scissors, cmdHeld: true) == .scissors,
      "R TOOLS CMD: ⌘ in the audio editor's Select mode must slice")
for m in TrackTool.allCases {
    check(MomentaryToolRule.trackTool(m, cmdHeld: true) == .pointer && MomentaryToolRule.trackTool(m, cmdHeld: false) == m,
          "R TOOLS CMD: ⌘ held must put the Tracks toolbar's \(m) mode aside for the secondary tool")
    var c = ClipPointerContext(); c.tool = .pencil; c.trackTool = MomentaryToolRule.trackTool(m, cmdHeld: true)
    check(ClipPointerRule.action(x: 120, y: 40, width: 240, height: 80, c, pointer: true) != .scissors,
          "R TOOLS CMD: ⌘ with the toolbar's \(m) mode must not cut a clip unless the secondary tool is Scissors")
}

// The arrangement Marquee is deliberately different from the other windows' primary Pointer.
check(ToolWindow.tracks.secondaryPieTools.first == .marquee && !ToolWindow.tracks.secondaryPieTools.contains(.pointer),
      "R MARQUEE: secondary Tracks pie substitutes Marquee")
check(ToolWindow.tracks.pieTools.first == .pointer && ToolWindow.tracks.pieTools.contains(.marquee),
      "R MARQUEE: touch pie keeps a route to primary Pointer")
check(ToolWindow.tracks.secondaryChoice(.pointer) == .marquee &&
      ToolWindow.pianoRoll.secondaryChoice(.pointer) == .pointer &&
      ToolWindow.audioEditor.secondaryChoice(.pointer) == .pointer, "R MARQUEE: legacy alternate only remaps Tracks")
var marqueeContext = ClipPointerContext(); marqueeContext.tool = .marquee; marqueeContext.cmdHeld = true
marqueeContext.isAudio = true; marqueeContext.contextual = true; marqueeContext.crossfadeLeft = true
marqueeContext.crossfadeRight = true
for x in [0.0, 5, 120, 235, 240] { for y in [0.0, 40, 80] {
    check(ClipPointerRule.action(x: x, y: y, width: 240, height: 80, marqueeContext, pointer: true) == .marquee,
          "R MARQUEE: all clip points, including trim/fade corners")
} }
let lane = UUID(), source = Region(startBeats: 10)
let marqueeRange = MarqueeRange(tracks: [lane], start: 12, end: 15)
if let parts = marqueeRange.partition(source), let before = parts.before, let after = parts.after {
    check(before.startBeats == 10 && before.endBeats == 12 && parts.middle.startBeats == 12 &&
          parts.middle.endBeats == 15 && after.startBeats == 15 && after.endBeats == 18, "R MARQUEE: exact, non-rippling pieces")
    check(before.offsetBeats == 1 && parts.middle.offsetBeats == 3 && after.offsetBeats == 6,
          "R MARQUEE: original file offsets preserved")
    check([before, parts.middle, after].allSatisfy { $0.source == source.source } &&
          Set([before.id, parts.middle.id, after.id]).count == 3 && before.id == source.id,
          "R MARQUEE: source identity retained, pieces have independent region IDs")
    check(before.fadeInBeats == 1 && before.fadeOutBeats == 0 && parts.middle.fadeInBeats == 0 &&
          parts.middle.fadeOutBeats == 0 && after.fadeOutBeats == 1, "R MARQUEE: outer fades remain")
} else { check(false, "R MARQUEE: missing three-part interval") }
var loopedSource = source
loopedSource.looped = true; loopedSource.loopLengthBeats = 2
if let loopedParts = marqueeRange.partition(loopedSource), let left = loopedParts.before, let right = loopedParts.after {
    check([left, loopedParts.middle, right].allSatisfy { $0.audioLoopAnchor == 1 && $0.audioLoopPeriod == 2 },
          "R MARQUEE: splitting a repeat retains its original source anchor and period")
    check(loopedParts.middle.offsetBeats == 1 && right.offsetBeats == 2,
          "R MARQUEE: each repeated piece starts at the original audible source phase")
} else { check(false, "R MARQUEE: missing looped interval") }
for range in [MarqueeRange(tracks: [lane], start: 0, end: 10),
              MarqueeRange(tracks: [lane], start: 18, end: 22),
              MarqueeRange(tracks: [lane], start: 14, end: 14)] {
    check(range.partition(source) == nil, "R MARQUEE: empty/disjoint/touching range changes nothing")
}
let whole = MarqueeRange(tracks: [lane], start: 0, end: 20).partition(source)
check(whole?.before == nil && whole?.middle.id == source.id && whole?.after == nil, "R MARQUEE: fully covered clip keeps identity")
var marqueeMIDI = source; marqueeMIDI.kind = .midi
check(marqueeRange.partition(marqueeMIDI) == nil, "R MARQUEE: audio operations leave MIDI untouched")

// The visible iPad pointer with ⌘: each editor's claim is worked out again from the ⌘ tool
// (CursorEngine.reresolve on ⌘ down / up), so the claim passed in is the ⌘ tool's own
// Intelligent Cursor shape; it wins over the tool's plain icon.
let clipContext = CursorClaim(kind: .trimLeft, level: CursorLevel.object)
let rollContext = CursorClaim(kind: .moveNote, level: CursorLevel.surface)
var cmdClip = ClipPointerContext(); cmdClip.tool = .scissors; cmdClip.isAudio = true; cmdClip.cmdHeld = true; cmdClip.contextual = true
let clipContextCmd = CursorClaim(kind: ClipPointerRule.action(x: 120, y: 40, width: 240, height: 80, cmdClip, pointer: true).cursor, level: CursorLevel.object)
// ⌘ held never cuts the Intelligent Cursor's shapes: edges, fade handles and crossfade corners
// stay what they are with every ⌘ tool; only the middle takes the tool.
for t in ToolWindow.tracks.cmdTools where t != .eraser {
    var c = cmdClip; c.tool = t
    check(ClipPointerRule.action(x: 2, y: 40, width: 240, height: 80, c, pointer: true) == .trimLeft,
          "R CURSOR CMD: ⌘ \(t) must keep a clip's start edge a trim")
    check(ClipPointerRule.action(x: 238, y: 40, width: 240, height: 80, c, pointer: true) == .trimRight,
          "R CURSOR CMD: ⌘ \(t) must keep a clip's end edge a trim")
    check(ClipPointerRule.action(x: 4, y: 78, width: 240, height: 80, c, pointer: true) == .fadeIn,
          "R CURSOR CMD: ⌘ \(t) must keep an audio clip's fade-in handle")
    var x = c; x.crossfadeRight = true
    check(ClipPointerRule.action(x: 236, y: 2, width: 240, height: 80, x, pointer: true) == .crossfadeOut,
          "R CURSOR CMD: ⌘ \(t) must keep an audio clip's crossfade corner")
}
for t in ToolWindow.pianoRoll.cmdTools where t != .eraser {
    check(RollPointerRule.action(tool: t, note: .tail, cmdHeld: true) == .resizeEnd
          && RollPointerRule.action(tool: t, note: .head, cmdHeld: true) == .trimStart,
          "R CURSOR CMD: ⌘ \(t) must keep a note's ends resizable")
}
check(RollPointerRule.action(tool: .scissors, note: .body, cmdHeld: true) == .cut, "R CURSOR CMD: ⌘ Scissors still cuts a note's body")
for t in AudioEditorTool.allCases where t != .eraser {
    check(AudioEditorPointerRule.cursor(selectMode: false, tool: t, edge: .start, leftHalf: true, copyHeld: false, cmdHeld: true) == .trimLeft
          && AudioEditorPointerRule.cursor(selectMode: false, tool: t, edge: .end, leftHalf: false, copyHeld: false, cmdHeld: true) == .trimRight,
          "R CURSOR CMD: ⌘ \(t) must keep an audio editor region's edges a trim")
}
check(AudioEditorPointerRule.cursor(selectMode: false, tool: .split, edge: .middle, leftHalf: true, copyHeld: false, cmdHeld: true) == .razor,
      "R CURSOR CMD: ⌘ Split still shows the razor in a region's middle")
var fadeClip = ClipPointerContext(); fadeClip.tool = .fade; fadeClip.isAudio = true
let fadeContextCmd = CursorClaim(kind: ClipPointerRule.action(x: 20, y: 40, width: 240, height: 80, fadeClip, pointer: true).cursor, level: CursorLevel.object)
let rollContextCmd = CursorClaim(kind: .paint, level: CursorLevel.surface)
let physicalKnob = CursorClaim(kind: .rotary, level: CursorLevel.control)
let windowEdge = CursorClaim(kind: .windowResize, level: CursorLevel.window)
check(MomentaryCursorRule.shown(contextual: clipContext, main: nil, secondary: .scissors, command: false) == .trimLeft,
      "R CURSOR CMD: without Command the clip auto-shows its trim pointer")
check(MomentaryCursorRule.shown(contextual: clipContextCmd, main: nil, secondary: .scissors, command: true) == .razor,
      "R CURSOR CMD: Command turns a clip's trim cursor into the Scissors' razor")
check(MomentaryCursorRule.shown(contextual: fadeContextCmd, main: nil, secondary: .fade, command: true) == .fadeIn,
      "R CURSOR CMD: Command with Fade shows the Intelligent Cursor's fade-in side, not a plain Fade icon")
check(MomentaryCursorRule.shown(contextual: rollContextCmd, main: nil, secondary: .paint, command: true) == .paint,
      "R CURSOR CMD: Command visually shows Paint over a MIDI note instead of Move")
check(MomentaryCursorRule.shown(contextual: rollContext, main: nil, secondary: .paint, command: false) == .moveNote,
      "R CURSOR CMD: releasing Command immediately restores automatic note Move")
check(MomentaryCursorRule.shown(contextual: physicalKnob, main: nil, secondary: .scissors, command: true) == .rotary,
      "R CURSOR CMD: independent knobs retain their own pointer and drag")
check(MomentaryCursorRule.shown(contextual: windowEdge, main: nil, secondary: .scissors, command: true) == .windowResize,
      "R CURSOR CMD: window edges retain their own resize pointer")
check(MomentaryCursorRule.shown(contextual: nil, main: nil, secondary: .gain, command: true) == .clipGain,
      "R CURSOR CMD: Command shows the selected secondary in empty editor space")
check(MomentaryCursorRule.shown(contextual: nil, main: nil, secondary: .gain, command: false) == nil,
      "R CURSOR CMD: empty editor space returns the system arrow on Command release")
check(CursorPick.winningClaim(["clip": clipContext, "knob": physicalKnob], covering: [])?.level == CursorLevel.control,
      "R CURSOR CMD: the top hit-test preserves priority for real hardware controls")

// MARK: Tools follow the key focus (ToolWindowFocus)

check(ToolWindowFocus.window(focus: .tracks, editorShowsAudio: true) == .tracks, "R TOOL FOCUS: Tracks in focus must use the Tracks area's tools")
check(ToolWindowFocus.window(focus: .editor, editorShowsAudio: true) == .audioEditor, "R TOOL FOCUS: the audio editor in focus must use its own tools")
check(ToolWindowFocus.window(focus: .editor, editorShowsAudio: false) == .pianoRoll, "R TOOL FOCUS: the piano roll in focus must use its own tools")
check(ToolWindowFocus.window(focus: .mixer, editorShowsAudio: true) == nil, "R TOOL FOCUS: the Mixer has no tools")
check(ToolWindow.audioEditor.cmdTools.contains(.gain), "R TOOL FOCUS: Clip Gain must be an audio editor ⌘ tool")

// MARK: ⌥ tap vs ⌥ hold (OptionKeyRule)

typealias OK = OptionKeyRule
check(OK.onRelease(heldFor: 0.1, usedForOther: false, pieOpen: false, stayedPut: true) == .openPie,
      "R OPTION KEY: a quick ⌥ tap must open the tool pie")
for held in [0.35, 0.5, 1, 3, 10.0] {
    check(OK.onRelease(heldFor: held, usedForOther: false, pieOpen: false, stayedPut: true) == .nothing,
          "R OPTION KEY: holding ⌥ \(held) s must never open the pie (a hold is the copy key)")
    check(OK.onRelease(heldFor: held, usedForOther: false, pieOpen: true, stayedPut: true) == .nothing,
          "R OPTION KEY: holding ⌥ \(held) s with the pie open must never pick from it")
}
for held in [0.05, 0.2, 2.0] {
    for put in [false, true] {
        check(OK.onRelease(heldFor: held, usedForOther: true, pieOpen: false, stayedPut: put) == .nothing,
              "R OPTION KEY: ⌥ used for a drag copy, scroll or shortcut must not open the pie")
        check(OK.onRelease(heldFor: held, usedForOther: true, pieOpen: true, stayedPut: put) == .closePie,
              "R OPTION KEY: an ⌥-drag copy with a tapped-open pie must close it without a pick")
    }
}
check(OK.onRelease(heldFor: 0.1, usedForOther: false, pieOpen: false, stayedPut: false) == .nothing,
      "R OPTION KEY: ⌥ tapped while the pointer travels must not open the pie")
check(OK.onRelease(heldFor: 0.1, usedForOther: false, pieOpen: true, stayedPut: false) == .pickHovered,
      "R OPTION KEY: tapping ⌥ again with the pie open must pick the slice pointed at")

// MARK: ⌘ key state from the event stream (CmdKeyRule)

typealias CP = CmdKeyRule.Phase
for now in [false, true] {
    check(CmdKeyRule.held(now: now, cmd: [.began], flagsCommand: true), "R CMD KEY: ⌘ down must hold")
    check(CmdKeyRule.held(now: now, cmd: [.held], flagsCommand: true), "R CMD KEY: ⌘ still down must hold")
    check(!CmdKeyRule.held(now: now, cmd: [.ended], flagsCommand: false), "R CMD KEY: ⌘ up must let go")
    check(CmdKeyRule.held(now: now, cmd: [.cancelled], flagsCommand: false) == now,
          "R CMD KEY: a cancelled ⌘ (focus moved, system overlay) must leave ⌘ as it was, never let go")
    check(CmdKeyRule.held(now: now, cmd: [.ended, .held], flagsCommand: true), "R CMD KEY: one ⌘ up with the other ⌘ down must hold")
    check(CmdKeyRule.held(now: now, cmd: [], flagsCommand: true), "R CMD KEY: another key with ⌘ in its flags must hold")
    check(!CmdKeyRule.held(now: now, cmd: [], flagsCommand: false), "R CMD KEY: another key without ⌘ must let go (a missed key-up)")
    check(CmdKeyRule.held(now: now, cmd: [], flagsCommand: nil) == now, "R CMD KEY: an event with no key info must change nothing")
}
// A whole hold: down, focus moves (cancel), the overlay shows, click, then the real key-up.
var h = false
for (phases, flags) in [([CP.began], true), ([CP.cancelled], false), ([CP](), true), ([CP.ended], false)] as [([CP], Bool)] {
    h = CmdKeyRule.held(now: h, cmd: phases, flagsCommand: flags)
    if phases == [.cancelled] || phases.isEmpty { check(h, "R CMD KEY: ⌘ must stay held through a focus change while the key is down") }
}
check(!h, "R CMD KEY: the real key-up must end the hold")
// Holds seen only in event flags (the key-down went to another responder) vs real key-downs.
check(CmdKeyRule.synced(now: false, fromKey: false, keyboard: nil, flagsCommand: true), "R CMD KEY: a click with ⌘ must turn ⌘ on")
check(!CmdKeyRule.synced(now: true, fromKey: false, keyboard: nil, flagsCommand: false), "R CMD KEY: a flags-only hold must end on the next move without ⌘ (no stuck tool)")
check(CmdKeyRule.synced(now: true, fromKey: true, keyboard: nil, flagsCommand: false), "R CMD KEY: a move without flags must never end a real key hold")
check(CmdKeyRule.synced(now: true, fromKey: false, keyboard: true, flagsCommand: false), "R CMD KEY: the keyboard saying ⌘ is down must hold")
check(!CmdKeyRule.synced(now: false, fromKey: false, keyboard: false, flagsCommand: false), "R CMD KEY: nothing held stays off")
check(CmdKeyRule.synced(now: true, fromKey: true, keyboard: false, flagsCommand: true), "R CMD KEY: a pointer snapshot never releases a real key hold")
check(CmdKeyRule.synced(now: true, fromKey: true, keyboard: false, flagsCommand: false), "R CMD KEY: a lagging keyboard snapshot waits for key-up")

// MARK: Eraser
for w in [ToolWindow.tracks, .pianoRoll, .audioEditor] {
    check(w.cmdTools.contains(.eraser), "R ERASER: every editor offers Eraser")
}
var eraseClip = ClipPointerContext(); eraseClip.tool = .eraser; eraseClip.cmdHeld = true; eraseClip.isAudio = true
for x in [0.0, 120.0, 240.0] {
    check(ClipPointerRule.action(x: x, y: 40, width: 240, height: 80, eraseClip, pointer: true) == .erase, "R ERASER: clip edges and body erase")
}
for note in [nil, RollNotePart.head, .body, .tail] {
    check(RollPointerRule.cursor(RollPointerRule.action(tool: .eraser, note: note, cmdHeld: true), copyHeld: false) == .eraser, "R ERASER: piano roll uses eraser on every note part")
}
for edge in [nil, RegionEdge.start, .middle, .end] {
    check(AudioEditorPointerRule.cursor(selectMode: false, tool: .eraser, edge: edge, leftHalf: true, copyHeld: false, cmdHeld: true) == .eraser, "R ERASER: audio editor cursor matches the selected tool")
}
// MARK: Right mouse button (Settings › View › Mouse)

let rightWindows: [ToolWindow] = [.tracks, .pianoRoll, .audioEditor]
for w in rightWindows as [ToolWindow?] + [nil] {
    for covered in [false, true] {
        check(RightClickRule.action(mode: .contextMenu, window: w, covered: covered, assigned: .scissors) == .menu,
              "R RIGHT CLICK: Opens Context Menu must always open the menu")
    }
}
for mode in [RightClickMode.tool, .toolMenu] {
    check(RightClickRule.action(mode: mode, window: nil, covered: false, assigned: .scissors) == .menu,
          "R RIGHT CLICK: off the editing windows (headers, mixer, toolbars) a right-click must open the menu in \(mode)")
    for w in rightWindows {
        check(RightClickRule.action(mode: mode, window: w, covered: true, assigned: .scissors) == .menu,
              "R RIGHT CLICK: over a floating window a right-click must open its menu in \(mode)")
    }
}
for w in rightWindows {
    check(RightClickRule.action(mode: .toolMenu, window: w, covered: false, assigned: nil) == .toolMenu,
          "R RIGHT CLICK: Opens Tool Menu must open the pie in \(w)")
    check(w.pieTools.contains(RightClickRule.defaultTool(w)), "R RIGHT CLICK: \(w)'s default right-click tool must be one of its tools")
    for t in EditTool.allCases {
        let a = RightClickRule.action(mode: .tool, window: w, covered: false, assigned: t)
        check(a == .tool(w.pieTools.contains(t) ? t : .pointer),
              "R RIGHT CLICK: \(w) with \(t) assigned gave \(a)")
        for main in w.pieTools {
            check(RightClickRule.tool(in: w, rightHeld: (w, t), normal: main) == t,
                  "R RIGHT CLICK: the right button held in \(w) must give its tool \(t) over the main \(main)")
            check(RightClickRule.tool(in: w, rightHeld: nil, normal: main) == main,
                  "R RIGHT CLICK: with no right button the main tool \(main) must stay")
            for other in rightWindows where other != w {
                check(RightClickRule.tool(in: other, rightHeld: (w, t), normal: main) == main,
                      "R RIGHT CLICK: the right button held in \(w) must not change \(other)'s tool")
            }
        }
    }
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

// Native geometric routing: an editor leaf can win without a nested SwiftUI hover.
let scopeCover = UUID(), anotherCover = UUID()
let clip1 = CursorRoutingRule.Target(id: UUID(), window: .tracks, level: CursorLevel.object, order: 1, tie: 0, layer: nil)
let clip2 = CursorRoutingRule.Target(id: UUID(), window: .tracks, level: CursorLevel.object, order: 1, tie: 1, layer: nil)
let selectedTake = CursorRoutingRule.Target(id: UUID(), window: .tracks, level: CursorLevel.object+1, order: 0, tie: 0, layer: nil)
let note = CursorRoutingRule.Target(id: UUID(), window: .pianoRoll, level: CursorLevel.surface, order: 0, tie: 0, layer: nil)
let audioLane = CursorRoutingRule.Target(id: UUID(), window: .audioEditor, level: CursorLevel.surface, order: 0, tie: 0, layer: scopeCover)
check(CursorRoutingRule.target([clip1, clip2, note], in: .tracks, covering: []) == clip2, "R NATIVE ROUTE: same-start clips follow actual draw order")
check(CursorRoutingRule.target([clip2, selectedTake], in: .tracks, covering: []) == selectedTake, "R NATIVE ROUTE: selected overlapping take wins")
check(CursorRoutingRule.target([clip1, note], in: .pianoRoll, covering: []) == note, "R NATIVE ROUTE: MIDI editor excludes arrangement")
check(CursorRoutingRule.target([clip1, audioLane], in: .audioEditor, covering: [scopeCover]) == audioLane, "R NATIVE ROUTE: presented lane owns its own frame")
check(CursorRoutingRule.target([clip1, note, audioLane], in: .tracks, covering: [anotherCover]) == nil, "R NATIVE ROUTE: floating window blocks underlying clips")
check(CursorRoutingRule.target([clip1, note], in: nil, covering: []) == nil, "R NATIVE ROUTE: no editor inside mixer or toolbar")
check(CursorRoutingRule.quiet(mixerMoving: true, overMixer: true) && !CursorRoutingRule.quiet(mixerMoving: true, overMixer: false) && !CursorRoutingRule.quiet(mixerMoving: false, overMixer: true), "R NATIVE ROUTE: mixer scroll rests only its own pointer")

print("cursor: \(passed) passed, \(failed.count) failed")
for f in failed.prefix(25) { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
