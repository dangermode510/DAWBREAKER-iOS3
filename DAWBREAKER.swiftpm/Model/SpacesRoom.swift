// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The six listening translations. Ordering is persisted as the Spaces Audio FX room parameter.
enum SpacesRoom: String, CaseIterable, Codable, Hashable {
    static let effectTypeID = "danger.spaces"
    case studio, club, car, boombox, cellphone, humanLinear

    var title: String {
        switch self {
        case .studio: return "Professional Studio"
        case .club: return "Club"
        case .car: return "Car Stereo"
        case .boombox: return "Bluetooth Boombox"
        case .cellphone: return "Cellphone"
        case .humanLinear: return "Human Linear"
        }
    }

    var use: String {
        switch self {
        case .studio: return "Balance, EQ and stereo placement"
        case .club: return "Sub bass and kick translation"
        case .car: return "Mid bass and vocal edge"
        case .boombox: return "Portable speaker punch and width"
        case .cellphone: return "Vocal and melody audibility"
        case .humanLinear: return "Uncolored reference"
        }
    }
}
