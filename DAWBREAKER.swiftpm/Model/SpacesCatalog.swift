// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

enum SpacesBundleResources {
    static func url(_ name: String, extension fileExtension: String) -> URL? {
        // SwiftPM flattens .process("Resources"); XcodeGen can retain the folder.
        #if SWIFT_PACKAGE
        let bundles = [Bundle.module, Bundle.main]
        #else
        let bundles = [Bundle.main]
        #endif
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: fileExtension) { return url }
            if let url = bundle.url(forResource: name, withExtension: fileExtension, subdirectory: "Resources") { return url }
        }
        return nil
    }
}

/// The published AutoEq response shapes are loaded once, on the control thread. A catalog
/// profile is a model/variant measurement, not a claim about an individual's fit or seal.
struct SpacesCatalogProfile: Codable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let rig: String
    let db10: [Int16]

    private static let compoundBrands = ["64 Audio", "Bowers & Wilkins", "Bang & Olufsen", "Dan Clark Audio",
                                         "Master & Dynamic", "Ultimate Ears", "Vision Ears", "Final Audio"]

    /// Group labels come from the measured model name; no brand or response is invented.
    var brand: String {
        Self.compoundBrands.first { name.hasPrefix($0 + " ") } ?? String(name.split(separator: " ").first ?? "Other")
    }

    var kindTitle: String {
        switch kind {
        case "over-ear": return "Over-ear"
        case "in-ear": return "In-ear"
        default: return "Earbud"
        }
    }
}

enum SpacesTarget: String, CaseIterable, Hashable {
    case flat, harman, studio

    var title: String {
        switch self {
        case .flat: return "Neutral Reference"
        case .harman: return "Harman"
        case .studio: return "Studio Reference"
        }
    }
}

struct SpacesCatalog: Decodable {
    let version: Int
    let upstreamRevision: String
    let profiles: [SpacesCatalogProfile]
    let targets: [String: [String: [Int16]]]

    static let gridCount = 128
    static let shared: SpacesCatalog = {
        guard let url = SpacesBundleResources.url("SpacesProfiles", extension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(SpacesCatalog.self, from: data),
              catalog.version == 1, catalog.profiles.count > 666,
              Set(catalog.profiles.map(\.id)).count == catalog.profiles.count,
              catalog.profiles.allSatisfy({ $0.db10.count == SpacesCatalog.gridCount }) else {
            return SpacesCatalog(version: 0, upstreamRevision: "", profiles: [], targets: [:])
        }
        return catalog
    }()
    private static let index: [String: SpacesCatalogProfile] =
        Dictionary(uniqueKeysWithValues: shared.profiles.map { ($0.id, $0) })

    func profile(_ id: String?) -> SpacesCatalogProfile? {
        guard let id else { return nil }
        guard let profile = Self.index[id], profile.db10.count == Self.gridCount else { return nil }
        return profile
    }

    /// 128 equally spaced log-frequency samples, 20 Hz–20 kHz, with 0.1 dB quantization.
    static func response(_ samples: [Int16], at hz: Double) -> Double {
        guard samples.count == gridCount, hz.isFinite, hz > 0 else { return 0 }
        let x = min(Double(gridCount - 1), max(0, log(hz / 20) / log(1000) * Double(gridCount - 1)))
        let i = min(gridCount - 2, Int(x))
        let t = x - Double(i)
        return (Double(samples[i]) * (1 - t) + Double(samples[i + 1]) * t) * 0.1
    }

    /// A raw coupler measurement is not acoustically flat. Correct toward the chosen target
    /// measured on the same source rig, normalized at 1 kHz so absolute fixture level cancels.
    func correction(input: SpacesCatalogProfile, target: SpacesTarget,
                    simulation: SpacesCatalogProfile?, at hz: Double) -> Double {
        let desired = simulation?.db10 ?? targets[input.kind]?[target.rawValue]
        guard let desired, desired.count == Self.gridCount,
              (simulation.map { $0.kind == input.kind && !$0.rig.isEmpty && $0.rig == input.rig } ?? true) else { return 0 }
        let current = Self.response(input.db10, at: hz)
        let selected = Self.response(desired, at: hz)
        let atReference = Self.response(desired, at: 1_000) - Self.response(input.db10, at: 1_000)
        return min(12, max(-12, selected - current - atReference))
    }
}
