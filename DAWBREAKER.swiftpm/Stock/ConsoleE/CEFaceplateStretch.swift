// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import SwiftUI

/// Filling a screen that is wider than the picture without distorting it:
/// only the plain columns listed in `bands` widen (panel margins, the empty
/// parts of the top panel, the preset display). Every knob, button, lamp and
/// legend keeps its exact shape; controls simply move with the columns.
extension FaceplateArt {
    /// This faceplate widened by `extra` points, with every control position
    /// moved to match. All views read the returned geometry, so touch areas,
    /// pointers, lit buttons and readouts line up with the widened picture.
    func stretched(by extra: CGFloat) -> FaceplateArt {
        guard extra > 0.5 else { return self }
        func x(_ value: CGFloat, _ y: CGFloat) -> CGFloat { mapX(value, y: y, extra: extra) }
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: x(p.x, p.y), y: p.y) }
        func rect(_ r: CGRect) -> CGRect {
            let minX = x(r.minX, r.midY), maxX = x(r.maxX, r.midY)
            return CGRect(x: minX, y: r.minY, width: maxX - minX, height: r.height)
        }
        return FaceplateArt(
            isPhone: isPhone,
            size: CGSize(width: size.width + extra, height: size.height),
            baseImage: baseImage, partsImage: partsImage,
            parts: parts.mapValues { Part(atlas: $0.atlas, frame: rect($0.frame)) },
            knobs: knobs.mapValues { Knob(center: point($0.center), radius: $0.radius, pictureAngle: $0.pictureAngle) },
            buttons: buttons.mapValues(rect), keys: keys.mapValues(rect),
            valueChips: valueChips.mapValues(point), readouts: readouts.mapValues(rect),
            presetText: rect(presetText), meterSegments: meterSegments, meterSegmentHalf: meterSegmentHalf,
            gainReductionRows: gainReductionRows, faderCapIndexY: faderCapIndexY,
            faderHit: rect(faderHit), metersHit: rect(metersHit), faderChip: point(faderChip),
            bands: bands, helpAreas: helpAreas.mapValues(rect), extraWidth: extra)
    }

    /// The Platinum iPhone picture has silver keys and a silver preset
    /// display, so text drawn on them is dark.
    var lightKeys: Bool { isPhone && baseImage.hasSuffix("Platinum") }

    /// Both iPhone pictures fill the screen and draw their own top rail
    /// around the Dynamic Island, keys and all.
    var railAroundIsland: Bool { isPhone }

    /// Height of the middle of the island drawn on the iPhone rail.
    var islandMidY: CGFloat { lightKeys ? 68 : 69 }

    /// The Platinum iPhone picture prints its value windows; readouts cover them.
    var printedValueWindows: Bool { lightKeys }

    /// The fader's printed dB marks on this picture.
    var faderAnchors: [(Float, Double)] {
        lightKeys ? KnobScale.phonePlatinumFaderAnchors : isPhone ? KnobScale.phoneFaderAnchors : KnobScale.faderAnchors
    }

    /// The output meters' printed dB scale on this picture.
    var meterLabels: [(y: Double, db: Float)] {
        lightKeys ? KnobScale.phonePlatinumMeterLabels : isPhone ? KnobScale.phoneMeterLabels : KnobScale.meterLabels
    }

    /// The play/pause key, drawn on a plain part of the top rail left of the
    /// "?" key on iPad, same size as the "?" key. The iPhone rails print a
    /// play key of their own (right of BYPASS); it goes there.
    var playKey: CGRect {
        let picture = lightKeys ? CGRect(x: 222, y: 103, width: 61, height: 55)
            : isPhone ? CGRect(x: 207, y: 75, width: 58, height: 52) : CGRect(x: 140, y: 15, width: 63, height: 56)
        let minX = mapX(picture.minX, y: picture.midY, extra: extraWidth)
        let maxX = mapX(picture.maxX, y: picture.midY, extra: extraWidth)
        return CGRect(x: minX, y: picture.minY, width: maxX - minX, height: picture.height)
    }

    /// The band a point belongs to (by its height on the picture).
    func band(at y: CGFloat) -> StretchBand? {
        bands.first { y >= $0.minY && y < $0.maxY } ?? bands.last
    }

    /// Extra width given to each column of a band.
    func extras(for band: StretchBand, extra: CGFloat) -> [CGFloat] {
        let total = band.weights.reduce(0, +)
        guard total > 0 else { return band.columns.map { _ in 0 } }
        return band.weights.map { extra * $0 / total }
    }

    /// Where a picture x lands once its band has widened by `extra`.
    func mapX(_ x: CGFloat, y: CGFloat, extra: CGFloat) -> CGFloat {
        guard let band = band(at: y) else { return x }
        var shifted = x
        for (column, added) in zip(band.columns, extras(for: band, extra: extra)) where x > column {
            shifted += x >= column + 1 ? added : added * (x - column)
        }
        return shifted
    }
}

/// The faceplate picture drawn in slices so its plain columns can widen.
struct StretchedBase: View {
    let art: FaceplateArt

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(slices.enumerated()), id: \.offset) { _, slice in
                if let image = FaceplateImages.baseSlice(art, slice.source) {
                    image.resizable(resizingMode: .stretch)
                        .frame(width: slice.width, height: slice.source.height)
                        .position(x: slice.x + slice.width / 2, y: slice.source.midY)
                }
            }
        }
        .frame(width: art.size.width, height: art.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Slice { let source: CGRect; let x: CGFloat; let width: CGFloat }

    /// Picture pieces (in picture points) and where they go on screen.
    private var slices: [Slice] {
        let pictureWidth = art.size.width - art.extraWidth
        var result: [Slice] = []
        for band in art.bands {
            let height = band.maxY - band.minY
            var cursor: CGFloat = 0, screen: CGFloat = 0
            for (column, added) in zip(band.columns, art.extras(for: band, extra: art.extraWidth)) {
                if column > cursor {
                    // Each piece runs one point into the plain column after it,
                    // so no hairline seam can open between slices.
                    result.append(Slice(source: CGRect(x: cursor, y: band.minY, width: column - cursor + 1, height: height),
                                        x: screen, width: column - cursor + 1))
                    screen += column - cursor
                }
                // The plain one-point column, widened.
                result.append(Slice(source: CGRect(x: column, y: band.minY, width: 1, height: height),
                                    x: screen, width: 1 + added))
                screen += 1 + added
                cursor = column + 1
            }
            if pictureWidth > cursor {
                result.append(Slice(source: CGRect(x: cursor, y: band.minY, width: pictureWidth - cursor, height: height),
                                    x: screen, width: pictureWidth - cursor))
            }
        }
        // Widened columns first, so the ordinary pieces overlap them cleanly.
        return result.filter { $0.source.width == 1 } + result.filter { $0.source.width != 1 }
    }
}
