// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Session: floating windows tiled above the editor (Model/PluginWindowLayout.swift › EditorWindowTiles)
//
// While the piano roll or the audio editor is open (E), the Step Sequencer, Strum & Expression,
// plug-in and Efx Rack windows that show tile together above the editor's bar, under the Tracks
// area's focus strip, so the editor and the focused track both stay in view. Closing the
// editor lets each window go back to its own frame. A window filling the workspace (its ⤢ key)
// stays out of the tiles.

extension Session {
    /// RootView's workspace coordinate space (the floating windows' layers use the same origin).
    static let workspaceSpace = "DAWBREAKER.workspace"

    func setWorkspace(size: CGSize) { if workspaceSize != size { workspaceSize = size } }

    func setWorkspace(column: CGRect) { if workspaceColumn != column { workspaceColumn = column } }

    /// The Editors pane is open, not full screen, showing the piano roll or the audio editor.
    var editorTilesWindows: Bool {
        guard editorOpen, fullScreenDock == nil, editorSequencerID == nil,
              let id = editorTrackID, let kind = project.track(id)?.kind else { return false }
        return kind == .midi || kind == .audio
    }

    /// The windows to tile, left to right: Step Sequencer, Strum & Expression, plug-ins (MIDI FX,
    /// instruments, Audio FX), Efx Rack. Empty while the editor is not open.
    var editorTileItems: [EditorWindowTiles.Item] {
        guard editorTilesWindows, !popUpsHidden else { return [] }
        var items: [EditorWindowTiles.Item] = []
        if let m = floatingSequencerID, !fillsWorkspace(sequencerWindowFrame(m)) {
            items.append(.init(key: .sequencer(m), minimum: BeatWindowGeometry.minimumSize))
        }
        if expressionOpen { items.append(.init(key: .expression, minimum: ExpressionWindowGeometry.minimumSize)) }
        if !pluginWindowsTucked && !pluginWindowFullScreen {
            for id in pluginWindowOrder() { items.append(.init(key: .plugin(id), minimum: PluginWindowLayout.minimumSize)) }
        }
        if let r = floatingRackID, !fillsWorkspace(rackWindowFrame(r)) {
            items.append(.init(key: .rack(r), minimum: FloatingRackGeometry.minimumSize))
        }
        return items
    }

    /// The height the tiled windows need above the editor (0 when nothing is tiled): the docks
    /// leave the Tracks area this much more than its focus strip.
    var editorTileReserve: CGFloat {
        EditorWindowTiles.height(editorTileItems, width: workspaceColumn.width)
    }

    /// The band the windows tile in (workspace coordinates): across the centre column, from
    /// under the Tracks area's focus strip down to the first dock's bar.
    func editorTileBand() -> CGRect {
        let column = workspaceColumn
        let layout = dockLayout(column: column.height)
        let docks = openDocks.reduce(CGFloat(0)) { $0 + (layout[$1] ?? 0) + (hasDragBar($1) ? Self.dockBarHeight : 0) }
        let tracks = max(0, column.height - docks)
        return CGRect(x: column.minX, y: column.minY + Self.tracksMinimum,
                      width: column.width, height: max(0, tracks - Self.tracksMinimum))
    }

    /// Every tiled window's frame (empty while the editor is not open).
    var editorTiles: [FloatingWindowKey: CGRect] {
        let items = editorTileItems
        guard !items.isEmpty else { return [:] }
        return EditorWindowTiles.frames(items, in: editorTileBand())
    }

    /// `key`'s tile while the editor is open; nil: the window sits where it was left.
    func editorTile(_ key: FloatingWindowKey) -> CGRect? { editorTiles[key] }

    /// A window frame covering the whole workspace (a window's ⤢ fill).
    private func fillsWorkspace(_ r: CGRect?) -> Bool {
        guard let r, workspaceSize.width > 0 else { return false }
        return r.width >= workspaceSize.width - 0.5 && r.height >= workspaceSize.height - 0.5
    }
}
