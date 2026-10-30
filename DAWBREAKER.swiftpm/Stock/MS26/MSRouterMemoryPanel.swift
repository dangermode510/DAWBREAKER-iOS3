// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI

// MARK: - ROUTER MEMORY panel
//
// The 70 Patch Router setups, in the same panel as PATCH MEMORY (same kit: MemoryPanelKit.swift).
// It opens from the red display in the expanded PATCH ROUTER header; ◀ ▶ next to that display
// step through the setups without opening anything.
//
//   left    GROUPS: ALL, FILTER, PITCH & FM, PLAYING, SPACE & MOTION, MULTI CORD
//   middle  the setups. Tap one to plug its cords in.
//   right   what it does, every cord with its depth, and GENTLE / AS DESIGNED / DEEP.
//
// Loading a setup replaces the cords only (knobs stay). UNDO puts the previous cords back.

extension AudioEngineHost {
    /// Plug in one of the 70 router setups. `depth` 1 = as designed. Undoable.
    func loadRouterPreset(_ setup: MS26RouterPreset, depth: Float = 1) {
        replaceCables(setup.cables(depth: depth, colorShift: 0))
        showReadout("ROUTER  " + setup.title)
    }
}

extension MS26RouterPreset {
    /// The setup `offset` steps away from `current` (wraps around). From a custom patch,
    /// ▶ starts at the first setup and ◀ at the last.
    static func stepping(from current: MS26RouterPreset?, by offset: Int) -> MS26RouterPreset {
        let all = allCases
        guard let current, let index = all.firstIndex(of: current) else {
            return offset >= 0 ? all[0] : all[all.count - 1]
        }
        return all[(index + offset + all.count) % all.count]
    }

    /// "RTR 03" — position in the full list.
    var slotText: String { String(format: "RTR %02d", rawValue + 1) }
}

struct RouterMemoryPanel: View {
    let engine: AudioEngineHost
    let cables: [PanelCable]
    let onClose: () -> Void

    @State private var group: MS26RouterPreset.Group?
    @State private var selected: MS26RouterPreset?

    private var current: MS26RouterPreset? { MS26RouterPreset.matching(cables) }

    var body: some View {
        VStack(spacing: 0) {
            MemoryPanelHeader(title: "ROUTER MEMORY", status: statusText, onClose: onClose)
            Rectangle().fill(MS26Palette.line).frame(height: 1)
            HStack(spacing: 0) {
                groupColumn
                    .frame(width: MemoryPanelMetrics.sideWidth)
                Rectangle().fill(MS26Palette.line).frame(width: 1)
                setupGrid
                Rectangle().fill(MS26Palette.line).frame(width: 1)
                detailColumn
                    .frame(width: MemoryPanelMetrics.detailWidth)
            }
        }
        .background(MemoryPanelMetrics.background)
        .overlay(Rectangle().stroke(MS26Palette.memoryRed.opacity(0.55), lineWidth: 1.5))
        .onAppear {
            selected = current
            group = nil
        }
    }

    private var statusText: String {
        if let current { return current.title + " · \(cables.count) CORDS" }
        return cables.isEmpty ? "NO CORDS" : "CUSTOM · \(cables.count) CORDS"
    }

    // MARK: Left: groups

    private var groupColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    MemorySectionLabel("ROUTER SETUPS")
                    MemorySideRow(title: "ALL", count: MS26RouterPreset.allCases.count, icon: "square.grid.2x2.fill",
                                  active: group == nil) { group = nil }
                    MemorySectionLabel("GROUPS")
                    ForEach(MS26RouterPreset.Group.allCases, id: \.self) { item in
                        MemorySideRow(title: item.rawValue,
                                      count: MS26RouterPreset.allCases.filter { $0.group == item }.count,
                                      icon: item.icon,
                                      active: group == item) { group = item }
                    }
                }
                .padding(12)
            }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                MSMemoryButton(title: "UNPLUG ALL", systemImage: "cable.connector", enabled: !cables.isEmpty, destructive: true) {
                    engine.replaceCables([])
                }
                MemoryUndoButton(engine: engine, history: engine.history)
            }
            .padding(12)
        }
        .background(Color.black.opacity(0.28))
    }

    // MARK: Middle: the setups

    private var visible: [MS26RouterPreset] {
        guard let group else { return MS26RouterPreset.allCases }
        return MS26RouterPreset.allCases.filter { $0.group == group }
    }

    private var setupGrid: some View {
        ScrollView {
            LazyVGrid(columns: MemoryPanelMetrics.gridColumns, spacing: 8) {
                ForEach(visible, id: \.self) { setup in
                    MemorySlotCell(
                        slot: setup.rawValue + 1,
                        title: setup.title,
                        tag: setup.group.rawValue,
                        detail: "\(setup.cordList.count) CORDS",
                        isCurrent: current == setup,
                        isSelected: selected == setup,
                        onLoad: {
                            selected = setup
                            engine.loadRouterPreset(setup)
                        }
                    )
                }
            }
            .padding(12)
        }
    }

    // MARK: Right: the selected setup

    private var shown: MS26RouterPreset? { selected ?? current }

    private var detailColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            MatrixDisplayText(text: shown?.title ?? (cables.isEmpty ? "NO CORDS" : "CUSTOM"), pixelSize: 3.2, spacing: 1.0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)

            if let setup = shown {
                Text(setup.summary)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(MS26Palette.text.opacity(0.85))
                    .lineLimit(3)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(setup.cordList.enumerated()), id: \.offset) { index, cord in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(ms26CableColors[(setup.rawValue + index * 2) % ms26CableColors.count])
                                .frame(width: 10, height: 10)
                            Text(PanelLayout.shared.jack(cord.from).label + "  →  " + PanelLayout.shared.jack(cord.to).label)
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundStyle(MS26Palette.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Spacer(minLength: 4)
                            Text(String(format: "%+.2f", cord.depth))
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundStyle(MS26Palette.teal)
                        }
                    }
                }
                .padding(10)
                .background(Color.black.opacity(0.35))
                .overlay(Rectangle().stroke(MS26Palette.line, lineWidth: 1))
            } else {
                Text("These cords don't match a factory setup. Pick one to replace them, or keep patching by hand.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(MS26Palette.dim)
            }

            Spacer(minLength: 4)

            if let setup = shown {
                MemorySectionLabel("PLUG IN AT DEPTH")
                HStack(spacing: 8) {
                    MSMemoryButton(title: "GENTLE") { load(setup, depth: 0.5) }
                    MSMemoryButton(title: "AS DESIGNED", highlighted: current == setup) { load(setup, depth: 1) }
                    MSMemoryButton(title: "DEEP") { load(setup, depth: 1.5) }
                }
            }
            HStack(spacing: 8) {
                MSMemoryButton(title: "PREV", systemImage: "chevron.left") { step(-1) }
                MSMemoryButton(title: "NEXT", systemImage: "chevron.right") { step(1) }
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.22))
    }

    private func load(_ setup: MS26RouterPreset, depth: Float) {
        selected = setup
        engine.loadRouterPreset(setup, depth: depth)
    }

    private func step(_ offset: Int) {
        let next = MS26RouterPreset.stepping(from: shown, by: offset)
        if let group, next.group != group { self.group = nil }
        load(next, depth: 1)
    }
}

/// UNDO in the memory style, enabled only when there is something to undo.
private struct MemoryUndoButton: View {
    let engine: AudioEngineHost
    @ObservedObject var history: MS26UndoHistory

    var body: some View {
        MSMemoryButton(title: "UNDO", systemImage: "arrow.uturn.backward", enabled: history.canUndo) {
            engine.undo()
        }
    }
}
