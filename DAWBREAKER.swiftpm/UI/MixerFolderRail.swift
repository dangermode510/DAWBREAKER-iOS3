// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Track stacks as folders in the mixer (Model/MixerFolders.swift)
//
// MixerFolderRail: the band row over a strip, one level per stack it sits in, in that stack's
// colour. A band that runs on into the next strip reaches across the gap between them, so a
// folder reads as one bar from its main to its last strip; its ends are rounded. Every strip
// in a mixer gets the same rail height (the master gets an empty one), so nothing shifts.
// MixerFolderArrow: the disclosure arrow on a main's name plate (open / close the folder).

struct MixerFolderRail: View {
    let bands: [MixerFolderBand]
    let depth: Int
    /// The strip's width (the rail never sizes the strip's column).
    let width: CGFloat
    /// One band's height, and the space under each band.
    let level: CGFloat
    let gap: CGFloat
    /// Half the space between two strips: how far a band reaches to meet the next strip's.
    let bridge: CGFloat
    /// How far a folder's first / last band end sits in from its strip's edge.
    var inset: CGFloat = 0
    /// Each folder main's colour (the strips' states, so the rail never watches the session).
    let colors: [UUID: TrackColor]

    static func height(depth: Int, level: CGFloat, gap: CGFloat) -> CGFloat {
        CGFloat(MixerFolders.railHeight(depth: depth, level: Double(level), gap: Double(gap)))
    }

    var body: some View {
        VStack(spacing: gap) {
            ForEach(0..<depth, id: \.self) { (i: Int) in
                if i < bands.count {
                    band(bands[i])
                } else {
                    Color.clear.frame(height: level)
                }
            }
        }
        .padding(.bottom, gap)
        .frame(width: width, height: MixerFolderRail.height(depth: depth, level: level, gap: gap), alignment: .top)
        .accessibilityHidden(true)
    }

    private func band(_ b: MixerFolderBand) -> some View {
        let color: Color = colors[b.main]?.color ?? Hardware.accent
        let shape = FolderBandShape(roundLeading: b.starts, roundTrailing: b.ends, radius: level / 2)
        return shape.fill(color)
            .frame(height: level)
            .padding(.leading, b.starts ? inset : -bridge)
            .padding(.trailing, b.ends ? inset : -bridge)
    }
}

/// A bar with round ends only where its folder starts / ends (iOS 16 has no uneven rounded rectangle).
private struct FolderBandShape: Shape {
    let roundLeading: Bool
    let roundTrailing: Bool
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2, rect.width / 2)
        var p = Path()
        let left = roundLeading ? r : 0, right = roundTrailing ? r : 0
        p.move(to: CGPoint(x: rect.minX + left, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - right, y: rect.minY))
        if right > 0 {
            p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.midY), radius: r)
            p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
        } else {
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        p.addLine(to: CGPoint(x: rect.minX + left, y: rect.maxY))
        if left > 0 {
            p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.midY), radius: r)
            p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        } else {
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        }
        p.closeSubpath()
        return p
    }
}

/// The disclosure arrow on a stack main's strip: points right while the folder is closed, down
/// while it is open; tap = open / close (the same state as the main's track header chevron).
struct MixerFolderArrow: View {
    let mainID: UUID
    let collapsed: Bool
    /// The glyph's point size and the square it answers taps in.
    let size: CGFloat
    let hit: CGFloat
    let ink: Color
    @SessionRef private var session: Session

    var body: some View {
        Button { Motion.run(.folder) { session.toggleStackCollapsed(mainID) } } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(ink)
                .rotationEffect(.degrees(collapsed ? 0 : 90))
                .frame(width: hit, height: hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(collapsed ? "Open folder" : "Close folder")
    }
}
