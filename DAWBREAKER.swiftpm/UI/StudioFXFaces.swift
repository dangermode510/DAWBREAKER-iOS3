// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// Every effect has an independent full-window face with its own real controls, in the Spatial
// look (UI/SpatialFX.swift): live pictures of what goes in and comes out, machined knobs, and
// every parameter on one plate.

enum StudioFXFace {
    static func accent(for category: EffectCategory) -> FaceAccent {
        switch category {
        case .metering: return FaceAccent(light: Color(red: 0.07, green: 0.60, blue: 0.43),
                                          dark: Color(red: 0.32, green: 0.97, blue: 0.72))
        case .imaging: return FaceAccent(light: Color(red: 0.19, green: 0.46, blue: 0.82),
                                         dark: Color(red: 0.40, green: 0.79, blue: 1.0))
        case .utility: return FaceAccent(light: Color(red: 0.47, green: 0.40, blue: 0.12),
                                         dark: Color(red: 0.99, green: 0.79, blue: 0.30))
        case .eq: return FaceAccent(light: Color(red: 0.47, green: 0.27, blue: 0.77),
                                    dark: Color(red: 0.77, green: 0.56, blue: 1.0))
        case .dynamics: return FaceAccent(light: Color(red: 0.09, green: 0.45, blue: 0.73),
                                          dark: Color(red: 0.38, green: 0.77, blue: 1.0))
        case .distortion: return FaceAccent(light: Color(red: 0.67, green: 0.28, blue: 0.16),
                                            dark: Color(red: 1.0, green: 0.54, blue: 0.38))
        case .delay: return FaceAccent(light: Color(red: 0.18, green: 0.48, blue: 0.63),
                                       dark: Color(red: 0.33, green: 0.87, blue: 0.96))
        default: return FaceAccent(light: Color(red: 0.48, green: 0.31, blue: 0.69),
                                    dark: Color(red: 0.72, green: 0.58, blue: 0.94))
        }
    }

    /// MULTI-TAP DESIGNER and I/O share their engines (and so their editors) with TAPGRID and
    /// OUTPOST; every other one has the Spatial face for its job (UI/SpatialFXFaces.swift).
    @MainActor static func present(_ instance: KitInstance, category: EffectCategory) -> AnyView {
        switch instance.definition.typeID {
        case "danger.studiodelaydesigner": return InstrumentFaces.tapGrid(instance)
        case "danger.studioio": return InstrumentFaces.outpost(instance)
        default:
            return AnyView(InstrumentFaceRoot(instance: instance, accent: accent(for: category)) {
                SpatialFXStudioFace(instance: instance, category: category)
            })
        }
    }
}
