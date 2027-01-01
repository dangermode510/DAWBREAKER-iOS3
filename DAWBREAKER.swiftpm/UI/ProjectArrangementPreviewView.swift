// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// Static miniature of the picked tape: no live Tracks Area, timers, meters,
/// audio decoding, track names or thumbnail files. The light-weight drawing
/// uses the existing track and region colours and the same arrangement beats.
struct ProjectArrangementPreviewView: View {
    let preview: ProjectArrangementPreview
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            Canvas { ctx, size in draw(ctx, size: size) }
            if preview.rows.isEmpty {
                Text("No tracks yet")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DeckLook.textDim)
            } else if preview.regionCount == 0 {
                Text("No regions yet")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DeckLook.textDim)
            }
            if preview.isLimited {
                VStack {
                    Spacer()
                    Text("Large project · partial preview")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(DeckLook.textDim)
                        .padding(4).background(DeckLook.panel)
                }
            }
        }
        .background(shape.fill(DeckLook.field))
        .clipShape(shape)
        .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Arrangement preview")
        .accessibilityValue("\(preview.trackCount) tracks, \(preview.regionCount) placed regions" +
                            (preview.isLimited ? ", partial preview" : ""))
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        guard size.width > 36, size.height > 28 else { return }
        let ruler: CGFloat = 21
        let header = ProjectArrangementPreviewLayout.headerWidth(for: size.width)
        let width = size.width - header - 4
        let body = size.height - ruler
        let h = ProjectArrangementPreviewLayout.rowHeight(bodyHeight: body, rows: preview.rows.count)
        func x(_ beat: Double) -> CGFloat { header + CGFloat(preview.fraction(at: beat)) * width }
        func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, color: Color) {
            var path = Path()
            path.move(to: CGPoint(x: x0, y: y0))
            path.addLine(to: CGPoint(x: x1, y: y1))
            context.stroke(path, with: .color(color), lineWidth: 0.5)
        }

        // A colour tab replaces the full-size header (the miniature has no names).
        context.fill(Path(CGRect(x: 0, y: 0, width: header, height: size.height)), with: .color(DeckLook.raised))
        context.fill(Path(CGRect(x: header, y: 0, width: width + 4, height: ruler)), with: .color(DeckLook.raised))
        for (index, row) in preview.rows.enumerated() {
            let y = ruler + CGFloat(index) * h
            if index % 2 == 0 {
                context.fill(Path(CGRect(x: header, y: y, width: width + 4, height: h)),
                             with: .color(DeckLook.text.opacity(0.035)))
            }
            let tabPad = min(2, h * 0.12)
            let tab = CGRect(x: 3, y: y + tabPad, width: header - 6, height: max(0.5, h - tabPad * 2))
            context.fill(Path(roundedRect: tab, cornerRadius: min(2, h / 4)),
                         with: .color(row.color.color.opacity(row.muted ? 0.32 : 0.9)))
            line(0, y + h, size.width, y + h, color: DeckLook.divider)
        }

        // Ruler + grid, tied to real project bar numbers, not viewport zoom.
        let count = Int(max(1, min(32, width / 44)))
        for bar in preview.gridBars(maximum: count) {
            let at = x(Double(bar * preview.beatsPerBar))
            line(at, ruler, at, size.height, color: DeckLook.separator)
            context.draw(Text("\(bar + 1)").font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(DeckLook.textDim), at: CGPoint(x: at + 3, y: ruler / 2), anchor: .leading)
        }
        line(header, ruler, size.width, ruler, color: DeckLook.separator)
        line(header, ruler, header, size.height, color: DeckLook.separator)

        for (index, row) in preview.rows.enumerated() {
            let y = ruler + CGFloat(index) * h
            let pad = min(2, h * 0.12)
            let clipHeight = max(0.5, h - pad * 2)
            for clip in row.clips {
                let left = x(clip.start), right = x(clip.end)
                // A sub-pixel clip gets one visible pixel anchored at its real start.
                let w = min(width + header - left, max(1, right - left))
                guard w > 0 else { continue }
                let rect = CGRect(x: left, y: y + pad, width: w, height: clipHeight)
                let shape = Path(roundedRect: rect, cornerRadius: min(2, clipHeight / 4))
                let alpha = row.muted || clip.muted ? 0.28 : 0.82
                let color = clip.color.color
                context.fill(shape, with: .color(color.opacity(alpha)))
                // Audio uses a small inset centre line; MIDI has a small paired
                // note-style dash. These are type marks, not invented waveforms.
                if w >= 9 && clipHeight >= 6 {
                    let ink = DeckLook.text.opacity(0.55)
                    let leftInk = left + 3, rightInk = min(right - 3, left + 11)
                    if clip.kind == .audio {
                        line(leftInk, rect.midY, rightInk, rect.midY, color: ink)
                    } else {
                        line(leftInk, rect.midY + 1.5, (leftInk + rightInk) / 2, rect.midY + 1.5, color: ink)
                        line((leftInk + rightInk) / 2, rect.midY - 1.5, rightInk, rect.midY - 1.5, color: ink)
                    }
                }
            }
        }
    }
}
