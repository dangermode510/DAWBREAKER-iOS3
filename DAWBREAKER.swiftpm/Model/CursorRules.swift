// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Intelligent Cursor: the rules (UI/CursorEngine.swift draws them)
//
// With a trackpad or mouse the pointer shows what a click or drag at that spot will do: trim a
// clip's start, pull its fade, move a note, turn a knob. Each editor asks the same pure rule its
// drag uses to pick the action, so the shape shown and the edit made can never disagree. Pure
// (no UIKit) so tools/cursor/check.sh runs every rule on Linux.
//
// Priority, from the top:
//  1. The Mixer shows control shapes, while editing tools stay in the editors.
//  2. An active press holds the shape it began with (`CursorLatch`).
//  3. Real controls and window/panel borders keep their own hardware cursor.
//  4. ⌘ held: the Option pie's assigned secondary cursor over editing surfaces.
//  5. ⌘ released: Intelligent Cursor auto-selects fades, trim edges, move,
//     pencil, note resize and other hovered editing actions.
//  6. Else the window's ordinary main tool, or the system pointer.
// Hover claims are chosen by drawing priority (`CursorPick`) and resolved only
// on actual hover/modifier changes, never per audio block or per video frame.

/// What the pointer shows. `.select` is the system pointer.
enum CursorKind: String, CaseIterable {
    case select
    // General editing
    case move, hand, grab, grabbing, copy, resizeH, resizeV, windowResize
    // Audio editing
    case trimLeft, trimRight, fadeIn, fadeOut, crossfade, razor, stretch, loop, fadeTool
    /// A clip's gain: the Clip Gain tool and its slider (drag up / down).
    case clipGain
    // MIDI and automation
    case pencil, paint, stamp, marquee, moveNote, resizeNote, velocity, automationPencil, eraser
    // Mixer and plug-ins
    case rotary, fader, pan, parameter
    // Built-in instruments' own faces (MS26 jacks and switches, BreaKing pads)
    case jack, toggle, pad

    /// A window tool's shape over empty space (nil: the Pointer, the system pointer).
    init?(tool: EditTool) {
        switch tool {
        case .pointer: return nil
        case .marquee: self = .marquee
        case .pencil: self = .pencil
        case .paint: self = .paint
        case .eraser: self = .eraser
        case .scissors: self = .razor
        case .fade: self = .fadeTool
        case .gain: self = .clipGain
        case .stamp: self = .stamp
        case .loop: self = .loop
        case .stretch: self = .stretch
        case .copy: self = .copy
        }
    }

    /// The shape while the press that started on it is down: an open hand closes.
    var pressed: CursorKind {
        switch self {
        case .grab, .hand, .move, .moveNote, .jack: return .grabbing
        default: return self
        }
    }
}

/// Settings › App › View › Cursor › Cursor Style.
enum CursorStyle: String, CaseIterable, Identifiable {
    /// Bold shapes, easy to see at a glance.
    case standard = "Standard"
    /// Smaller, finer shapes for close editing.
    case precision = "Precision"
    var id: String { rawValue }
    /// How large the shapes are drawn.
    var scale: CGFloat { self == .standard ? 1 : 0.78 }
}

/// Which band of the screen a claim sits in: higher bands are drawn over lower ones.
enum CursorLevel {
    /// An editor's whole surface (piano roll grid, velocity lane, automation lane, audio editor lane).
    static let surface = 1
    /// One object on a surface (a clip). Clips that overlap order by start: the later on top.
    static let object = 2
    /// Borders between panels, ruler handles.
    static let border = 3
    /// Knobs, faders, sliders.
    static let control = 4
    /// A floating window's edges and corner.
    static let window = 5
}

/// One view's claim on the pointer while the pointer is over it.
struct CursorClaim: Equatable {
    var kind: CursorKind
    var level: Int
    /// Drawing order inside the level (larger is on top).
    var order: Double = 0
    /// The floating window the view is drawn in (nil: the workspace itself).
    var layer: UUID? = nil
}

/// Which claim the pointer shows: only views not covered by a floating window answer
/// (GestureShieldRule), then the highest level, then the highest order; ties go to the source
/// name so the answer never depends on the order claims came in.
enum CursorPick {
    /// Preserve the winning priority: Command overrides editor claims, not knobs
    /// or floating-window borders.
    static func winningClaim(_ claims: [String: CursorClaim], covering: Set<UUID>) -> CursorClaim? {
        var best: (key: String, claim: CursorClaim)? = nil
        for (k, c) in claims where GestureShieldRule.answers(layer: c.layer, covering: covering) {
            guard let b = best else { best = (k, c); continue }
            if (c.level, c.order) > (b.claim.level, b.claim.order) || ((c.level, c.order) == (b.claim.level, b.claim.order) && k > b.key) {
                best = (k, c)
            }
        }
        return best?.claim
    }

    static func choose(_ claims: [String: CursorClaim], covering: Set<UUID>) -> CursorKind? {
        winningClaim(claims, covering: covering)?.kind
    }
}

/// Mixer controls show their hardware shapes; editor claims and the Command tool never enter it.
enum MixerCursorRule {
    static func shown(claim: CursorClaim?, held: CursorKind?) -> CursorKind? {
        if let held { return FixedCursorRule.isControl(held) ? held : nil }
        guard let claim, claim.level >= CursorLevel.control,
              FixedCursorRule.isControl(claim.kind) else { return nil }
        return claim.kind
    }
}

/// Rule 1: a click holds the shape it started on until it lets go, whatever it passes over.
struct CursorLatch: Equatable {
    private(set) var held: CursorKind? = nil
    var isHeld: Bool { held != nil }
    /// A trackpad / mouse press went down while `showing` was shown.
    mutating func press(showing: CursorKind) { if held == nil { held = showing.pressed } }
    /// A knob, fader or slider drag started under a trackpad / mouse press: it shows that
    /// control's shape until the press lets go, whatever the press began with.
    mutating func grab(_ control: CursorKind) { held = control.pressed }
    mutating func release() { held = nil }
}

/// A press that ended unseen (its lift went to a view that was taken off the screen mid-drag)
/// must never keep its shape: the first pointer move with nothing pressed lets it go.
extension CursorLatch {
    mutating func hovered(pressed: Bool) -> Bool {
        guard isHeld, !pressed else { return false }
        release()
        return true
    }
}

/// A view that reports on every pointer move over it (a clip, the piano roll grid, an automation
/// lane, the audio editor) keeps its claim only while it keeps reporting. The pointer moving on
/// without a word from it means the pointer left without the view hearing it (a drag ended
/// outside it, the view moved or was rebuilt under a resting pointer): the claim goes, so a trim
/// or fade shape can never stay stuck over empty space.
enum CursorFreshness {
    /// Pointer moves seen on the window since the view last reported, and how far the pointer has
    /// gone from where it was then, before the claim counts as left behind. A view's own hover
    /// event for a move may come a little before or after the window's, so a few moves of slack.
    static let moves = 6
    static let distance = 8.0

    struct Stamp: Equatable {
        var serial: Int
        /// Where the pointer was (window points); nil = not seen yet.
        var x: Double?
        var y: Double?
    }

    static func isStale(_ s: Stamp, serial: Int, x: Double, y: Double) -> Bool {
        guard serial - s.serial >= moves else { return false }
        guard let sx = s.x, let sy = s.y else { return true }
        return ((x - sx) * (x - sx) + (y - sy) * (y - sy)).squareRoot() >= distance
    }
}

/// Leaving a view takes its claim off a moment later, unless another view claims first: moving
/// from one clip to the next never flashes the system pointer between them.
enum CursorGrace {
    static let seconds = 0.06
}

/// Settings › App › View › Cursor › Cursor Shapes.
enum CursorMode: String, CaseIterable, Identifiable {
    /// One shape per job: the tool in use, a knob, a fader, a border. Nothing morphs on hover
    /// inside an editor; a press shows the job it started until it lets go (FixedCursorRule).
    case fixed = "Fixed"
    /// The pointer shows what a click will do where it rests (MomentaryCursorRule).
    case intelligent = "Intelligent"
    var id: String { rawValue }
}

/// The settings, read once when they change (AppSettings).
struct CursorOptions: Equatable {
    var mode: CursorMode = .intelligent
    var style: CursorStyle = .standard
    var transitions = true
    var contextual = true
    /// Fade and crossfade corners on audio clips (a press job in both modes).
    var contextualActive: Bool { contextual }
}

/// Fixed cursor shapes (R CURSOR FIXED). Each job has one shape, assigned, not guessed:
///  - a tool shows its own shape over its window (Pencil, Paint, Scissors, Stamp, Clip Gain,
///    Fade, Loop, Stretch, Copy, Eraser…), the Pointer the system arrow;
///  - a knob, fader, slider, panel border or window edge shows its own shape under the pointer;
///  - a loop point or punch locator shows |↔|;
///  - a press shows the job it starts (trim, fade, move, turn, slide) until every touch is up.
/// Clips, notes and lanes never change the shape on hover.
enum FixedCursorRule {
    /// The shape while nothing is pressed. `claim`: the top view under the pointer; `tool`: the
    /// tool a click uses now in the window under the pointer (⌘-aware, nil outside an editor).
    static func shown(claim: CursorClaim?, tool: EditTool?, resizeHandle: Bool) -> CursorKind? {
        if let claim, claim.level >= CursorLevel.border, claim.kind != .select { return claim.kind }
        if resizeHandle { return .resizeH }
        return tool.flatMap(CursorKind.init(tool:))
    }

    /// The shape a press holds: the job under it, else the tool. `.select` = the system arrow.
    static func pressed(claim: CursorClaim?, tool: EditTool?, resizeHandle: Bool) -> CursorKind {
        if let claim, claim.kind != .select { return claim.kind.pressed }
        if resizeHandle { return .resizeH }
        return tool.flatMap(CursorKind.init(tool:)) ?? .select
    }

    /// The shapes a knob, fader or slider drag holds (also in the mixer, where nothing is hovered).
    static func isControl(_ k: CursorKind) -> Bool {
        k == .rotary || k == .fader || k == .pan || k == .parameter
    }
}

// MARK: - Tracks area clips

/// What a press on a clip does (the drag in UI/TracksRegionView.swift switches on this).
enum ClipAction: Equatable {
    case move, copy, trimLeft, trimRight, stretchLeft, stretchRight, scissors, loop, marquee, fadeIn, fadeOut
    /// The audio clip's gain (the Clip Gain tool): drag up / down (Model/ClipGain.swift).
    case gain
    /// The crossfade with the audio clip on the left (this clip's start) or on the right (its end):
    /// Model/Crossfades.swift.
    case crossfadeIn, crossfadeOut, erase

    var cursor: CursorKind {
        switch self {
        case .move: return .move
        case .copy: return .copy
        case .trimLeft: return .trimLeft
        case .trimRight: return .trimRight
        case .stretchLeft, .stretchRight: return .stretch
        case .scissors: return .razor
        case .erase: return .eraser
        case .loop: return .loop
        case .marquee: return .marquee
        case .fadeIn: return .fadeIn
        case .fadeOut: return .fadeOut
        case .crossfadeIn, .crossfadeOut: return .crossfade
        case .gain: return .clipGain
        }
    }

    /// The fade side the action works on (nil: not a fade).
    var fadeSide: ClipAction? {
        switch self {
        case .fadeIn, .crossfadeIn: return .fadeIn
        case .fadeOut, .crossfadeOut: return .fadeOut
        default: return nil
        }
    }
}

/// Everything about a clip and the keys that decides its action.
struct ClipPointerContext: Equatable {
    var tool: EditTool = .pointer
    var trackTool: TrackTool = .pointer
    var isAudio = false
    /// ⌥ held: the edges stretch.
    var optionHeld = false
    /// Shift or ⌥ held: the middle copies.
    var copyHeld = false
    /// Contextual Tool Switching is on (fade handles on audio clips).
    var contextual = false
    /// ⌘ is held (the tool is the ⌘ tool): the Intelligent Cursor's handles and edges keep
    /// their own shapes and actions; only the clip's middle takes the ⌘ tool (R CURSOR CMD).
    var cmdHeld = false
    /// The clip's fade lengths on screen (points).
    var fadeInWidth: Double = 0
    var fadeOutWidth: Double = 0
    /// Another audio clip on the track meets or overlaps this one's start / end (a crossfade
    /// partner, Crossfade.leftPartner / rightPartner): that side's fade handle is a crossfade.
    var crossfadeLeft = false
    var crossfadeRight = false
}

enum ClipPointerRule {
    /// The bands along a clip's bottom (fade handles) and top (crossfade handles, where another
    /// audio clip meets it), never more than a third of its height each.
    static let fadeBand = 20.0
    /// How close to an existing fade's end its handle catches (points).
    static let handleReach = 12.0
    /// The round handle drawn at each fade corner (UI/TracksRegionView.swift › fadeKey), points.
    static let handleDiameter = 12.0
    /// The zone shown last grows by this much, so a pointer resting on a border never flickers
    /// between two shapes. A press reads the same zone, so the shape and the edit still agree.
    static let stickyMargin = 3.0

    static func fadeBandHeight(_ h: Double) -> Double { min(fadeBand, h / 3) }

    /// Where a fade's round handle is drawn (points from the clip's left edge): at the end of the
    /// fade, wherever across the clip that is, kept just inside the clip's edges. `fadeWidth` is
    /// the fade's length on screen; `atStart`: the fade-in (else the fade-out). The press catches
    /// the fade's real end (fadeHandle), so the dot must sit there too: a dot held back at the
    /// clip's middle while the fade ran on past it could no longer be grabbed.
    static func handleCentre(fadeWidth: Double, width w: Double, atStart: Bool) -> Double {
        let r = handleDiameter / 2
        let end = atStart ? fadeWidth : w - fadeWidth
        return min(max(end, r + 1), max(r + 1, w - r - 1))
    }

    /// The action at (x, y) on a clip `w` × `h` points (x from its left edge, y from its top).
    /// `pointer`: the press is a trackpad / mouse (the fade handles are a pointer feature; a finger
    /// keeps the touch rules). `sticky`: the action shown last on this clip.
    static func action(x: Double, y: Double, width w: Double, height h: Double, _ c: ClipPointerContext,
                       pointer: Bool, sticky: ClipAction? = nil) -> ClipAction {
        // Eraser takes the entire hit clip, including its edges.
        if c.tool == .eraser { return .erase }
        // The explicitly selected Marquee covers the whole clip, including all corners.
        if c.tool == .marquee && c.trackTool != .split { return .marquee }
        // ⌘ held: the fade handles, crossfade corners and trim edges stay what they are.
        if c.cmdHeld, pointer, let kept = handleOrEdge(x: x, y: y, width: w, height: h, c, sticky: sticky) { return kept }
        if c.tool == .scissors || c.trackTool == .split { return .scissors }
        switch c.tool {
        case .marquee: return .marquee
        case .fade where c.isAudio: return x < w / 2 ? .fadeIn : .fadeOut
        case .gain where c.isAudio: return .gain
        default: break
        }
        if c.trackTool == .loop { return .loop }
        let stretch = c.optionHeld || c.trackTool == .stretch
        if !stretch, c.contextual, pointer, c.isAudio {
            // Top corners at a join: the crossfade. Bottom corners: the clip's own fades.
            if let f = fadeOrCrossfade(x: x, y: y, width: w, height: h, c, sticky: sticky) { return f }
        }
        return edge(x: x, width: w, stretch: stretch, sticky: sticky) ?? (c.copyHeld ? .copy : .move)
    }

    /// A fade handle, crossfade corner or trim edge under the pointer (the Pointer's own rules),
    /// or nil for the clip's middle.
    static func handleOrEdge(x: Double, y: Double, width w: Double, height h: Double, _ c: ClipPointerContext,
                             sticky: ClipAction?) -> ClipAction? {
        let stretch = c.optionHeld
        if !stretch, c.contextual, c.isAudio {
            if let f = fadeOrCrossfade(x: x, y: y, width: w, height: h, c, sticky: sticky) { return f }
        }
        return edge(x: x, width: w, stretch: stretch, sticky: sticky)
    }

    /// The crossfade corner (top, only on a side another audio clip meets) or the clip's own
    /// fade handle (bottom) under the pointer, or nil.
    private static func fadeOrCrossfade(x: Double, y: Double, width w: Double, height h: Double,
                                        _ c: ClipPointerContext, sticky: ClipAction?) -> ClipAction? {
        if c.crossfadeLeft || c.crossfadeRight,
           let f = fadeHandle(x: x, y: y, width: w, height: h, c, top: true, sticky: sticky) {
            return f == .fadeIn ? .crossfadeIn : .crossfadeOut
        }
        return fadeHandle(x: x, y: y, width: w, height: h, c, top: false, sticky: sticky)
    }

    /// The trim (or, with `stretch`, stretch) edge under the pointer, or nil for the clip's
    /// middle. An edge already being used stays picked `stickyMargin` further in.
    private static func edge(x: Double, width w: Double, stretch: Bool, sticky: ClipAction?) -> ClipAction? {
        let m = stickyMargin
        let z = RegionEdge.zone(width: w)
        let start = x <= z || (x <= z + m && (sticky == .trimLeft || sticky == .stretchLeft))
        let end = x >= w - z || (x >= w - z - m && (sticky == .trimRight || sticky == .stretchRight))
        let left: ClipAction = stretch ? .stretchLeft : .trimLeft
        let right: ClipAction = stretch ? .stretchRight : .trimRight
        switch (start, end) {
        case (true, false): return left
        case (false, true): return right
        case (true, true): return x < w / 2 ? left : right
        default: return nil
        }
    }

    /// A ⌘ click at `x` on a clip `w` wide lands on a trim edge the Intelligent Cursor keeps, so
    /// the ⌘ tool's tap (the Scissors' cut) stands aside there.
    static func cmdKeepsEdge(x: Double, width w: Double, cmdHeld: Bool) -> Bool {
        cmdHeld && RegionEdge.hit(x: x, width: w) != .middle
    }

    /// The handle under the pointer, as the side it works on (.fadeIn = the clip's start,
    /// .fadeOut = its end), or nil. `top`: the crossfade band along the clip's top, only on a
    /// side another audio clip meets; otherwise the fade band along its bottom. A handle sits in
    /// the band's corner or at the end of a fade already drawn; the nearer one when both reach.
    static func fadeHandle(x: Double, y: Double, width w: Double, height h: Double, _ c: ClipPointerContext,
                           top: Bool, sticky: ClipAction?) -> ClipAction? {
        // The side shown last in this band (it holds 3 pt more).
        let held: ClipAction? = top
            ? (sticky == .crossfadeIn ? .fadeIn : sticky == .crossfadeOut ? .fadeOut : nil)
            : (sticky == .fadeIn || sticky == .fadeOut ? sticky : nil)
        let band = fadeBandHeight(h) + (held != nil ? stickyMargin : 0)
        guard w >= 24, top ? (y >= 0 && y <= band) : (y <= h && y >= h - band) else { return nil }
        let left = !top || c.crossfadeLeft, right = !top || c.crossfadeRight
        let z = RegionEdge.zone(width: w)
        func reach(_ a: ClipAction) -> Double { handleReach + (held == a ? stickyMargin : 0) }
        var inDist = Double.infinity, outDist = Double.infinity
        // A drawn fade's end under the pointer: it beats the other side's bare corner, so a fade
        // pulled all the way across the clip (its dot now in the far corner) is grabbed again.
        var inEnd = false, outEnd = false
        if left {
            if x <= z + (held == .fadeIn ? stickyMargin : 0) { inDist = x }
            if c.fadeInWidth > 0, abs(x - c.fadeInWidth) <= reach(.fadeIn) { inDist = min(inDist, abs(x - c.fadeInWidth)); inEnd = true }
        }
        if right {
            if x >= w - z - (held == .fadeOut ? stickyMargin : 0) { outDist = w - x }
            if c.fadeOutWidth > 0, abs(x - (w - c.fadeOutWidth)) <= reach(.fadeOut) { outDist = min(outDist, abs(x - (w - c.fadeOutWidth))); outEnd = true }
        }
        if inDist == .infinity && outDist == .infinity { return nil }
        if inEnd != outEnd, inDist < .infinity, outDist < .infinity { return inEnd ? .fadeIn : .fadeOut }
        return inDist <= outDist ? .fadeIn : .fadeOut
    }
}

// MARK: - Piano roll

/// What a press on the piano roll grid does (Editors/RollNoteGrid.swift switches on this).
enum RollPointerAction: Equatable {
    case stamp, paint, marquee, cut, resizeEnd, trimStart, move, draw, lasso, erase
}

/// The part of a note under the pointer (RollGeometry.NoteGrab, apart from the editor).
enum RollNotePart: Equatable { case head, body, tail }

enum RollPointerRule {
    /// Mirrors the grid's press, in its order: the tool's own action first (Stamp, Paint,
    /// Marquee), then a note (Scissors cut, its ends trim, its body moves), then empty grid
    /// (Pencil draws, every other tool drag-selects).
    /// `cmdHeld`: ⌘ is held (the tool is the ⌘ tool): a note's ends still trim and resize, as the
    /// Pointer's do; the ⌘ tool takes the note's body and the empty grid (R CURSOR CMD).
    static func action(tool: EditTool, note: RollNotePart?, cmdHeld: Bool = false) -> RollPointerAction {
        if tool == .eraser { return .erase }
        if cmdHeld, let note, note != .body { return note == .tail ? .resizeEnd : .trimStart }
        switch tool {
        case .stamp: return .stamp
        case .paint: return .paint
        case .marquee: return .marquee
        default: break
        }
        if let note {
            if tool == .scissors { return .cut }
            switch note {
            case .tail: return .resizeEnd
            case .head: return .trimStart
            case .body: return .move
            }
        }
        return tool == .pencil ? .draw : .lasso
    }

    static func cursor(_ a: RollPointerAction, copyHeld: Bool) -> CursorKind {
        switch a {
        case .stamp: return .stamp
        case .paint: return .paint
        case .marquee: return .marquee
        case .cut: return .razor
        case .erase: return .eraser
        case .resizeEnd, .trimStart: return .resizeNote
        case .move: return copyHeld ? .copy : .moveNote
        case .draw: return .pencil
        case .lasso: return .select
        }
    }
}

// MARK: - Automation lanes

enum AutomationPointerAction: Equatable { case point, bend, draw, select }

enum AutomationPointerRule {
    /// Mirrors the lane's press: a point, then a curve handle, then empty lane (the Pencil
    /// draws, the Pointer drag-selects).
    static func action(onPoint: Bool, onHandle: Bool, pencil: Bool) -> AutomationPointerAction {
        if onPoint { return .point }
        if onHandle { return .bend }
        return pencil ? .draw : .select
    }

    static func cursor(_ a: AutomationPointerAction, copyHeld: Bool) -> CursorKind {
        switch a {
        case .point: return copyHeld ? .copy : .grab
        case .bend: return .resizeV
        case .draw: return .automationPencil
        case .select: return .select
        }
    }
}

// MARK: - ⌘ held: the secondary tool

/// Holding ⌘ in the Tracks area, the piano roll or the audio editor (R TOOLS, Model/Session+Tools.swift):
/// the click is the window's secondary (⌘) tool whatever the main tool is: Pointer, a tool-row
/// key, Select mode or a toolbar mode. Releasing ⌘ returns to the main tool
/// without changing the assigned secondary.
enum MomentaryToolRule {
    static func tool(main: EditTool, secondary: EditTool, cmdHeld: Bool) -> EditTool {
        cmdHeld ? secondary : main
    }
    /// The Tracks toolbar mode a click uses: ⌘ held puts it aside for the secondary tool.
    static func trackTool(_ mode: TrackTool, cmdHeld: Bool) -> TrackTool { cmdHeld ? .pointer : mode }
}

/// Intelligent Cursor is primary. Command temporarily draws the Option pie's
/// secondary tool over editing surfaces, without replacing the pointer for
/// independent controls, panel borders or floating-window handles.
/// The pointer's shape, ⌘ held or not (R CURSOR CMD). `contextual`: the claim under the pointer,
/// which every editor works out again from the tool a click uses NOW, so with ⌘ held it is
/// already the ⌘ tool's own Intelligent Cursor shape (trim edge, fade side, razor, note move…):
/// it wins over the tool's plain icon, which shows only where nothing claims. `secondary`: the
/// tool a click uses now in the window under the pointer.
enum MomentaryCursorRule {
    static func shown(contextual: CursorClaim?, main: CursorKind?, secondary: EditTool?,
                      command: Bool, resizeHandle: Bool = false) -> CursorKind? {
        if let contextual { return contextual.kind == .select ? nil : contextual.kind }
        if command, let secondary, let chosen = CursorKind(tool: secondary) {
            return chosen
        }
        if resizeHandle { return .resizeH }
        return main
    }
}

// MARK: - Right mouse button

/// What the mouse's right button (or a trackpad's two-finger click) does in the editing windows
/// (Settings › View › Mouse). Control-click always opens the context menu, whatever this says.
enum RightClickMode: String, CaseIterable, Identifiable {
    /// The item's context menu (UI/DAWMenu.swift), everywhere. The default.
    case contextMenu = "Opens Context Menu"
    /// In the Tracks area, piano roll and audio editor the right button IS the window's
    /// right-click tool while it is down (click and drag with it); elsewhere it opens menus.
    case tool = "Is Assigned to a Tool"
    /// In the editing windows a right-click opens the tool pie at the pointer; its pick becomes
    /// the window's main tool. Elsewhere it opens menus.
    case toolMenu = "Opens Tool Menu"
    var id: String { rawValue }
}

/// One right-button press, decided as it goes down (R RIGHT CLICK). `window`: the editing window
/// under the pointer (nil over track headers, the mixer, toolbars, panels). `covered`: a floating
/// window (plug-in, rack, pop-up) is over the press. `assigned`: the window's right-click tool.
enum RightClickRule {
    enum Action: Equatable { case menu, tool(EditTool), toolMenu }
    static func action(mode: RightClickMode, window: ToolWindow?, covered: Bool, assigned: EditTool?) -> Action {
        guard mode != .contextMenu, let window, !covered else { return .menu }
        if mode == .toolMenu { return .toolMenu }
        let t = assigned ?? .pointer
        return .tool(window.pieTools.contains(t) ? t : .pointer)
    }
    /// The right-click tool each window starts with: Scissors where clips are cut, Pencil in the roll.
    static func defaultTool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks, .audioEditor: return .scissors
        case .pianoRoll: return .pencil
        }
    }
    /// The tool a press uses in window `w`: the right button's tool while it holds `w`, else `normal`.
    static func tool(in w: ToolWindow, rightHeld: (window: ToolWindow, tool: EditTool)?, normal: EditTool) -> EditTool {
        guard let r = rightHeld, r.window == w else { return normal }
        return r.tool
    }
}

// MARK: - Tools follow the key focus

/// Which window's tools (the ⌥ pie, the pointer's tool shape, the Tracks area's Clip Gain slider)
/// follow the key focus (R TOOL FOCUS): the Tracks area, or the editor that is open (the audio
/// editor on an audio track, else the piano roll). The Mixer has no tools (nil).
enum ToolWindowFocus {
    enum Focus { case tracks, editor, mixer }
    static func window(focus: Focus, editorShowsAudio: Bool) -> ToolWindow? {
        switch focus {
        case .tracks: return .tracks
        case .editor: return editorShowsAudio ? .audioEditor : .pianoRoll
        case .mixer: return nil
        }
    }
}

// MARK: - ⌘ key state from the app's whole event stream

/// Every key event in the app passes UIApplication.sendEvent (CmdKeyWatch, UI/ToolCursor.swift),
/// whichever view holds the keyboard. This rule turns one event into ⌘ held or not (R CMD KEY).
/// A CANCELLED ⌘ press is not a release: iPadOS cancels the presses a view holds when the
/// keyboard focus moves (another view or window takes first responder, the system's ⌘-hold
/// overlay or menu bar shows) while the key is still down. Only a real key-up lets go.
enum CmdKeyRule {
    enum Phase { case began, held, ended, cancelled }
    /// `cmd`: the phases of this event's ⌘ presses (either ⌘ key). `flagsCommand`: whether the
    /// event's modifier flags carry ⌘ (nil: the event says nothing about the keys, e.g. a touch).
    static func held(now: Bool, cmd: [Phase], flagsCommand: Bool?) -> Bool {
        if cmd.contains(where: { $0 == .began || $0 == .held }) { return true }
        if cmd.contains(.ended) { return false }
        if !cmd.isEmpty { return now }                 // cancelled only: the key is still down
        return flagsCommand ?? now                     // another key: its flags tell
    }

    /// A click, touch, pointer move or wheel turn (Session.syncCmd). `fromKey`: the hold now on
    /// began with a real ⌘ key-down the app saw, so only the key-up ends it (hover flags can lag).
    /// A hold the app only learned of from an event's flags (the key-down went elsewhere, so its
    /// key-up will too) ends on the first such event without ⌘: the tool never sticks.
    static func synced(now: Bool, fromKey: Bool, keyboard: Bool?, flagsCommand: Bool) -> Bool {
        // A real key-down remains authoritative until its key-up. Pointer and wheel
        // snapshots can lag behind it, including a GameController false snapshot.
        if now && fromKey { return true }
        if let keyboard { return keyboard }
        if flagsCommand { return true }
        if now && !fromKey { return false }
        return now
    }
}

// MARK: - ⌥ tap vs ⌥ hold

/// ⌥ has two jobs, told apart by how long it is down (R OPTION KEY):
/// - a TAP (down and up within `tapLimit`, nothing else done, pointer still) opens the tool pie,
///   whose pick becomes the window's ⌘ tool; a tap while that pie is open picks the slice the
///   pointer is on;
/// - a HOLD is the copy key: ⌥-drag of regions, notes, automation points and plug-ins copies
///   instead of moving. A hold never opens the pie and never picks from it, however long it
///   lasts, so there is no wait before a click and the pie never covers the drag.
enum OptionKeyRule {
    /// Longest press that still counts as a tap.
    static let tapLimit: TimeInterval = 0.35

    enum Release: Equatable { case openPie, pickHovered, closePie, nothing }

    /// ⌥ came up after `heldFor` seconds. `usedForOther`: a click, touch, scroll or key happened
    /// during the press (a copy drag, ⌥-scroll zoom, an ⌥ shortcut). `pieOpen`: a pie opened by
    /// an earlier ⌥ tap is on screen. `stayedPut`: the pointer didn't travel during the press.
    static func onRelease(heldFor: TimeInterval, usedForOther: Bool, pieOpen: Bool, stayedPut: Bool) -> Release {
        let tap = heldFor < tapLimit && !usedForOther
        if pieOpen {
            if usedForOther { return .closePie }       // the press was a copy drag: the pie goes
            return tap ? .pickHovered : .nothing       // a hold leaves the open pie as it was
        }
        return tap && stayedPut ? .openPie : .nothing
    }
}

// MARK: - Audio editor

enum AudioEditorPointerRule {
    /// Mirrors the editor lane's press (Editors/AudioEditorView.swift › begin).
    /// `edge`: where on the region under the pointer (nil: no region); `leftHalf`: in its left half.
    static func cursor(selectMode: Bool, tool: AudioEditorTool, edge: RegionEdge?, leftHalf: Bool, copyHeld: Bool,
                       cmdHeld: Bool = false) -> CursorKind {
        if selectMode { return .marquee }
        if tool == .eraser { return .eraser }
        if let kept = keptEdge(cmdHeld: cmdHeld, edge: edge) { return kept == .start ? .trimLeft : .trimRight }
        if tool == .split { return .razor }
        guard let edge else { return .select }
        switch tool {
        case .trim:
            switch edge {
            case .start: return .trimLeft
            case .end: return .trimRight
            case .middle: return copyHeld ? .copy : .move
            }
        case .loop: return .loop
        case .stretch: return .stretch
        case .copy: return .copy
        case .fade: return leftHalf ? .fadeIn : .fadeOut
        case .gain: return .clipGain
        case .split: return .razor
        case .eraser: return .eraser
        }
    }

    /// ⌘ held over a region's start or end: it stays a trim edge whatever the ⌘ tool (R CURSOR CMD).
    static func keptEdge(cmdHeld: Bool, edge: RegionEdge?) -> RegionEdge? {
        guard cmdHeld, let edge, edge != .middle else { return nil }
        return edge
    }
}

// MARK: - Controls

enum ControlCursor {
    /// A knob's shape from its name: pan knobs show the pan pointer, every other knob the rotary.
    static func knob(named name: String?) -> CursorKind {
        guard let n = name?.lowercased() else { return .rotary }
        return n == "pan" || n.hasSuffix(" pan") || n.hasPrefix("pan ") ? .pan : .rotary
    }
}

// Window pointer routing is independent of nested SwiftUI hover gestures. A scope is an
// actual editing surface; higher-priority targets within its visible bounds own the cursor.
enum CursorRoutingRule {
    struct Target: Equatable {
        let id: UUID
        let window: ToolWindow
        let level: Int
        let order: Double
        let tie: Int
        let layer: UUID?
    }
    static func target(_ candidates: [Target], in window: ToolWindow?, covering: Set<UUID>) -> Target? {
        guard let window else { return nil }
        return candidates.filter { $0.window == window && GestureShieldRule.answers(layer: $0.layer, covering: covering) }
            .max { $0.level != $1.level ? $0.level < $1.level :
                $0.order != $1.order ? $0.order < $1.order :
                $0.tie != $1.tie ? $0.tie < $1.tie : $0.id.uuidString < $1.id.uuidString }
    }
    /// A sliding mixer under a stationary pointer remains cheap, but motion in one dock
    /// must never silence the independent editing surface the pointer actually occupies.
    static func quiet(mixerMoving: Bool, overMixer: Bool) -> Bool { mixerMoving && overMixer }
}
