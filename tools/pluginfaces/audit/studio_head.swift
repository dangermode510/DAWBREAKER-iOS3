// The MIDI FX and the effects wrapped from modules (audit.sh adds those from StudioFXSuite.swift):
// face name, label, unit, min, max, step names, id, tab separated.
import Foundation
func dump(_ n: String, _ s: [ParameterSpec]) { for p in s { print([n, p.label, "\(p.unit)", "\(p.minimum)", "\(p.maximum)", p.stepNames.joined(separator: "/"), p.id.rawValue].joined(separator: "\t")) } }
dump(ArpModule.descriptor.displayName, ArpModule.descriptor.parameters)
dump(ChordModule.descriptor.displayName, ChordModule.descriptor.parameters)
dump(ControlModule.descriptor.displayName, ControlModule.descriptor.parameters)
dump(RepeatModule.descriptor.displayName, RepeatModule.descriptor.parameters)
dump(GrooveModule.descriptor.displayName, GrooveModule.descriptor.parameters)
dump(KeymapModule.descriptor.displayName, KeymapModule.descriptor.parameters)
dump(VelocityModule.descriptor.displayName, VelocityModule.descriptor.parameters)
dump(RemapModule.descriptor.displayName, RemapModule.descriptor.parameters)
