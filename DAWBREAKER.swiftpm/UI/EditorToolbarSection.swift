// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™.
import SwiftUI

/// Independently collapsible toolbar group. The left arrow folds its controls;
/// the right arrow unfolds them, without changing any selected editing tool.
struct EditorToolbarSection<Content: View>: View {
    @State private var expanded = true
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.left" : "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Hardware.textPrimary)
                .padding(.horizontal, 7)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.control))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((expanded ? "Fold " : "Expand ") + title + " tools")
            if expanded { content }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
