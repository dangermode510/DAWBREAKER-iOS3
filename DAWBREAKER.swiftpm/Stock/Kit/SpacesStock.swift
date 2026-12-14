// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Project-owned state for a Spaces insert. The room and brightness also live in Kit's parameter
/// map for automation; correction choices and imported measurements stay in the state extras.
enum SpacesPluginState {
    private static let key = "spaces.state"

    static func settings(values: [Double], extras: KitExtras) -> SpacesSettings {
        let saved = extras.strings[key].flatMap { Data(base64Encoded: $0) }
            .flatMap { try? JSONDecoder().decode(SpacesSettings.self, from: $0) }
        var settings = saved ?? SpacesSettings()
        if values.indices.contains(SpacesFX.room), values[SpacesFX.room].isFinite {
            let index = min(max(Int(values[SpacesFX.room].rounded()), 0), SpacesRoom.allCases.count - 1)
            settings.room = SpacesRoom.allCases[index]
        }
        if values.indices.contains(SpacesFX.brightness), values[SpacesFX.brightness].isFinite {
            settings.brightnessDB = values[SpacesFX.brightness]
        }
        if values.indices.contains(SpacesFX.enabled) { settings.enabled = values[SpacesFX.enabled] >= 0.5 }
        return settings
    }

    static func settings(model: KitModel) -> SpacesSettings {
        settings(values: model.values, extras: model.extras)
    }

    static func update(_ settings: SpacesSettings, model: KitModel) {
        let encoded = (try? JSONEncoder().encode(settings))?.base64EncodedString()
        model.setMany("monitoring setup") { values, extras in
            values[SpacesFX.room] = Double(SpacesRoom.allCases.firstIndex(of: settings.room) ?? 0)
            values[SpacesFX.brightness] = settings.brightnessDB
            values[SpacesFX.enabled] = settings.enabled ? 1 : 0
            if let encoded { extras.strings[key] = encoded }
        }
    }
}
