import Foundation

// Only the device route is platform-specific in the production settings model.
enum AudioDevices { static let currentOutputUID = "fixture-route" }

@main struct SpacesRetirementChecks {
    static func main() throws {
        var count = 0
        for room in SpacesRoom.allCases {
            for enabled in [false, true] {
                for brightness in [-6.0, 0, 6] {
                    var prior = SpacesSettings()
                    prior.enabled = enabled
                    prior.room = room
                    prior.brightnessDB = brightness
                    prior.selectedMeasurementID = "measurement"
                    prior.selectedCatalogID = "catalog"
                    prior.catalogOutputUID = "fixture-route"
                    prior.targetID = SpacesTarget.harman.rawValue
                    prior.simulatedCatalogID = "simulation"
                    prior.measurements = [.init(id: "measurement", name: "Saved response", outputUID: "fixture-route", points: [.init(hz: 100, dB: -1)], kind: "monitor")]
                    let data = try JSONEncoder().encode(prior)
                    let decoded = try JSONDecoder().decode(SpacesSettings.self, from: data)
                    precondition(decoded == prior, "legacy prefs failed to decode")
                    count += 1
                    let retired = decoded.retiredDeviceMonitorState
                    var expected = decoded
                    expected.enabled = false
                    precondition(retired == expected && !retired.enabled, "retirement changed saved metadata or left monitor enabled")
                    count += 1
                    precondition(retired.retiredDeviceMonitorState == retired, "retirement isn't idempotent")
                    count += 1
                    precondition(decoded.enabled == enabled, "source settings (also used for inserts) were mutated")
                    count += 1
                }
            }
        }
        print("SPACES retirement: \(count)/\(count) compiled model assertions passed")
    }
}
