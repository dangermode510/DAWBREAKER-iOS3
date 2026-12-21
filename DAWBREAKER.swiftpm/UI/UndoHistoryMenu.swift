// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Undo history (the Undo key's context menu)
//
// A right-click, two-finger tap or Control-click on the Undo key opens the song's whole undo
// history (Model/ProjectStore.swift › UndoHistory, no step limit) in the app-drawn menu panel:
// newest step on top, five rows showing, the rest one scroll away. Picking a row takes that
// step and every newer one back as one move (Session.undo(steps:)); Redo then brings them back
// one at a time. Rows are built lazily, so a history of thousands of steps opens as fast as five.

struct UndoHistoryList: View {
    @ObservedObject var history: UndoHistory
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette

    init(history: UndoHistory) { self.history = history }

    /// Rows showing before the list scrolls; every row is the menu's 44 pt row.
    static let visibleRows = 5
    static let rowHeight: CGFloat = 44

    /// Height of the scrolling part for a history of `count` steps.
    static func listHeight(count: Int) -> CGFloat {
        CGFloat(min(max(count, 0), visibleRows)) * rowHeight
    }

    var body: some View {
        let count = history.undoCount
        VStack(alignment: .leading, spacing: 0) {
            Text(count == 0 ? "NOTHING TO UNDO" : (count == 1 ? "UNDO HISTORY · 1 STEP" : "UNDO HISTORY · \(count) STEPS"))
                .font(.system(size: ShellType.floor, weight: .semibold)).kerning(1.2)
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if count > 0 {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<count, id: \.self) { stepsBack in
                            row(stepsBack)
                        }
                    }
                    // The rows reach the panel's edges like every menu row (DAWMenuRow).
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, -14)
                .frame(height: Self.listHeight(count: count))
            }
        }
    }

    private func row(_ stepsBack: Int) -> some View {
        let name = Self.stepName(history.undoLabel(at: stepsBack))
        let steps = stepsBack + 1
        return Button { session.undo(steps: steps) } label: {
            HStack(spacing: 8) {
                Text(name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if steps > 1 {
                    Text("\(steps) steps")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityLabel(steps == 1 ? "Undo \(name)" : "Undo \(name) and the \(steps - 1) steps after it")
    }

    /// A step saved without a name still gets a row that reads.
    static func stepName(_ label: String) -> String {
        label.trimmingCharacters(in: .whitespaces).isEmpty ? "Edit" : label
    }
}
