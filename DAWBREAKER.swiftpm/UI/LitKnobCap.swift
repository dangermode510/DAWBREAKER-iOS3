// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - A photographed knob cap that turns under a fixed studio light
//
// Turning a whole photo of a knob turns its highlights with it, which is what makes an on-screen
// knob read as a sticker. On real hardware the lamp stays put: the spun-metal sheen and the rim
// glint stay where they are while the cap turns under them, and only the pointer moves.
//
// So each cap is stored in parts (made offline from the photo, pointer straight up):
//   <name>.png          the cap with its lighting taken out, the pointer painted over
//   <name>_shade.png    the light's darker side (multiply), never turned past the rest angle
//   <name>_glint.png    the light's brighter side (colour dodge), never turned past the rest angle
//   <name>_pointer.png  the pointer alone (paint or notch), drawn on top so the light never dims it
// At rest the parts put back the photograph exactly. Caps without the light files are drawn
// turned whole, as before.

struct LitKnobCap: View {
    @PaletteWatch() private var palette: ColorPalette
    /// The cap's image name (pointer straight up).
    let name: String
    let diameter: CGFloat
    /// Where the pointer sits in the printed art (degrees clockwise from up): the light is
    /// fixed at this angle, as photographed.
    let restAngle: Double
    /// Where the pointer points now.
    let angle: Double
    var animation: Animation? = nil
    var animationValue: Double = 0

    var body: some View {
        if let cap = palette.crayon ? ApprovedFaces.illustratedImage(name) : ApprovedFaces.image(name) {
            let turned = layer(cap).rotationEffect(.degrees(angle)).animation(animation, value: animationValue)
            if palette.crayon {
                ZStack {
                    turned
                    if let pointer = ApprovedFaces.illustratedImage(name + "_pointer") {
                        layer(pointer).rotationEffect(.degrees(angle)).animation(animation, value: animationValue)
                    }
                }.frame(width: diameter, height: diameter)
            } else if let shade = ApprovedFaces.illustratedImage(name + "_shade"), let glint = ApprovedFaces.illustratedImage(name + "_glint") {
                ZStack {
                    ZStack {
                        turned
                        layer(shade).rotationEffect(.degrees(restAngle)).blendMode(.multiply)
                        layer(glint).rotationEffect(.degrees(restAngle)).blendMode(.colorDodge)
                    }
                    .compositingGroup()
                    .mask(turned)
                    if let pointer = ApprovedFaces.illustratedImage(name + "_pointer") {
                        layer(pointer).rotationEffect(.degrees(angle)).animation(animation, value: animationValue)
                    }
                }
                .frame(width: diameter, height: diameter)
            } else {
                turned
            }
        }
    }

    private func layer(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().interpolation(.high).frame(width: diameter, height: diameter)
    }

    static func exists(_ name: String) -> Bool { ApprovedFaces.image(name) != nil }
}
