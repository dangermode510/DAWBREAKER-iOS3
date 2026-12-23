// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The A/B key on a plug-in window's bar (Model/PluginCompare.swift)
//
// A tap swaps A and B (the first tap makes B, a copy of A). Holding it opens Copy A to B /
// Copy B to A and Compare with Opened. The key reads "A/B" until there is a B, then the letter
// playing; it lights while B plays, or while the as-opened setting plays.

struct PluginCompareKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let tint: Color
    var height: CGFloat = 24
    @EnvironmentObject var session: Session

    var body: some View {
        let bank = session.pluginCompare[instanceID]
        let opened = session.comparingOpened.contains(instanceID)
        let lit = bank?.onB == true || opened
        Menu {
            Button { session.toggleCompareAB(instance: instanceID) } label: {
                Label(bank == nil ? "Make B (a copy of A)" : "Swap to \(bank?.onB == true ? "A" : "B")", systemImage: "arrow.left.arrow.right")
            }
            if let bank {
                Button { session.copyCompareToOther(instance: instanceID) } label: {
                    Label("Copy \(bank.playing) to \(bank.onB ? "A" : "B")", systemImage: "doc.on.doc")
                }
            }
            Divider()
            Button { session.toggleCompareOpened(instance: instanceID) } label: {
                Label(opened ? "Back to Edited" : "Compare with Opened", systemImage: "clock.arrow.circlepath")
            }
        } label: {
            Text(opened ? "OPEN" : (bank?.playing ?? "A/B"))
                .font(.system(size: 10, weight: .bold)).monospacedDigit()
                .foregroundStyle(lit ? Color.white : paletteWatch.textPrimary)
                .padding(.horizontal, 8).frame(minWidth: 36).frame(height: height)
                .background(PaletteRaised(corner: 5, pressed: lit, lit: lit ? tint : nil))
                .contentShape(Rectangle().inset(by: -4))
        } primaryAction: {
            // Not when the press was the start of a move of the window by its bar.
            if !WindowMoveLatch.justMoved { session.toggleCompareAB(instance: instanceID) }
        }
        .fixedSize()
        .accessibilityLabel("A B compare")
        .accessibilityValue(opened ? "Playing the setting from when the window opened" : (bank.map { "Playing \($0.playing)" } ?? "No B yet"))
        .accessibilityHint("Tap to swap. Hold for copy and compare with opened.")
    }
}
