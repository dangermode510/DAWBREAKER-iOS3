// Linux stand-ins with the same shape as the project model types RetiredModules touches
// (Model/Plugins.swift, Model/Project.swift, Model/Automation.swift, Model/PluginPresets.swift).
import Foundation
struct AUv3Component: Equatable, Hashable { var name = "" }
enum PluginSource: Equatable, Hashable {
    case internalModule(typeID: String)
    case auv3(AUv3Component)
    var internalTypeID: String? { if case .internalModule(let t) = self { return t }; return nil }
}
enum PluginKind { case instrument, midiEffect, audioEffect }
enum TrackKind { case audio, midi }
struct RackSlot: Equatable {
    var instanceID: UUID = UUID()
    var source: PluginSource
    var parameters: ParameterValues
    var dryWet: Double = 1
    var bypassed = false
    var modulePresetName: String? = nil
    var alternateParameters: ParameterValues? = nil
}
struct Rack: Equatable { var slots: [RackSlot?] = Array(repeating: nil, count: 16) }
enum AutomationTarget: Hashable { case volume, pan, parameter(instance: UUID, id: ParameterID) }
struct AutomationLane: Equatable { var id = UUID(); var target: AutomationTarget; var enabled = true }
struct Track { var name: String; var kind: TrackKind; var rack = Rack(); var automation: [AutomationLane] = []
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind } }
struct PluginPreset { var name: String; var source: PluginSource; var kind: PluginKind; var parameters: ParameterValues = [:] }
