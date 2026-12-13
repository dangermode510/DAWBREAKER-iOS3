// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Spaces belongs to the listening device, not a song or an Audio FX rack. Its processing is
/// applied after the live master and is absent from every offline render and export.
enum SpacesRoom: String, CaseIterable, Codable, Hashable {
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

struct SpacesMeasurementPoint: Codable, Equatable {
    var hz: Double
    var dB: Double
}

/// A measured headphone or monitor response, supplied by the user. No device is assigned an
/// invented calibration. The measurement should include the current ear tips, seal and any
/// adaptive EQ the device already applies.
struct SpacesMeasurement: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var outputUID: String? = nil
    var points: [SpacesMeasurementPoint]

    enum ImportError: Error, LocalizedError {
        case invalid
        var errorDescription: String? { "Choose a CSV with at least eight frequency, dB rows between 20 Hz and 20 kHz." }
    }

    static func parse(_ text: String, name: String) throws -> SpacesMeasurement {
        var points: [SpacesMeasurementPoint] = []
        for line in text.split(whereSeparator: \.isNewline).prefix(2048) {
            let cells = line.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\t" })
            guard cells.count >= 2,
                  let hz = Double(String(cells[0]).trimmingCharacters(in: .whitespaces)),
                  let dB = Double(String(cells[1]).trimmingCharacters(in: .whitespaces)),
                  hz.isFinite, dB.isFinite, (20...20_000).contains(hz), (-60...60).contains(dB) else { continue }
            points.append(.init(hz: hz, dB: dB))
        }
        let sorted = points.sorted { $0.hz < $1.hz }
        points = sorted.enumerated().compactMap { i, p in i > 0 && p.hz == sorted[i - 1].hz ? nil : p }
        guard points.count >= 8, let first = points.first, let last = points.last,
              first.hz <= 100, last.hz >= 8_000 else { throw ImportError.invalid }
        return SpacesMeasurement(id: UUID().uuidString, name: String(name.prefix(80)), points: Array(points.prefix(1024)))
    }

    /// Log-frequency interpolation. Correction is relative to 1 kHz; an arbitrary measurement
    /// level offset must never become a large global gain change.
    func response(at hz: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if hz <= first.hz { return first.dB }
        if hz >= last.hz { return last.dB }
        var lo = 0, hi = points.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].hz <= hz { lo = mid } else { hi = mid }
        }
        let a = points[lo], b = points[hi]
        let t = log(hz / a.hz) / log(b.hz / a.hz)
        return a.dB + (b.dB - a.dB) * t
    }

    func correction(at hz: Double) -> Double {
        min(9, max(-9, response(at: 1_000) - response(at: hz)))
    }
}

struct SpacesSettings: Codable, Equatable {
    var enabled = false
    var room: SpacesRoom = .studio
    var brightnessDB = 0.0
    var selectedMeasurementID: String? = nil
    var measurements: [SpacesMeasurement] = []
    /// Optional fields preserve decoding of Spaces settings written before the model catalog.
    var selectedCatalogID: String? = nil
    var catalogOutputUID: String? = nil
    var targetID: String? = nil
    var simulatedCatalogID: String? = nil

    var target: SpacesTarget { SpacesTarget(rawValue: targetID ?? "") ?? .flat }

    var selectedCatalogProfile: SpacesCatalogProfile? {
        guard selectedCatalogID != nil,
              catalogOutputUID == nil || catalogOutputUID == AudioDevices.currentOutputUID else { return nil }
        return SpacesCatalog.shared.profile(selectedCatalogID)
    }

    var simulatedCatalogProfile: SpacesCatalogProfile? {
        guard let input = selectedCatalogProfile,
              let candidate = SpacesCatalog.shared.profile(simulatedCatalogID),
              candidate.kind == input.kind, !candidate.rig.isEmpty,
              candidate.rig == input.rig else { return nil }
        return candidate
    }

    var selectedMeasurement: SpacesMeasurement? {
        guard selectedCatalogID == nil else { return nil }
        return measurements.first { $0.id == selectedMeasurementID &&
            ($0.outputUID == nil || $0.outputUID == AudioDevices.currentOutputUID) }
    }

    func correction(at hz: Double) -> Double {
        if let input = selectedCatalogProfile {
            return SpacesCatalog.shared.correction(input: input, target: target,
                                                    simulation: simulatedCatalogProfile, at: hz)
        }
        return selectedMeasurement?.correction(at: hz) ?? 0
    }
}
