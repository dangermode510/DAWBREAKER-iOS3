# MS26 port notes

Source: ../ms26/MS26.swiftpm
Excluded: MS26App.swift, ContentView.swift

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `HelpKey` → `MSHelpKey`
- `MIDIByteParser` → `MSMIDIByteParser`
- `MemoryButton` → `MSMemoryButton`
- `PresetInfo` → `MSPresetInfo`

## Extensions in this app (check for duplicate members across the module)

- `extension AudioEngineHost` in RouterMemoryPanel.swift
- `extension MS26FactoryBank` in FactoryPresetsAnalog2.swift, FactoryPresetsGenres2.swift, FactoryPresetsPatchLab.swift, FactoryPresetsWestCoast2.swift
- `extension MS26HelpSpots` in MS26Help.swift
- `extension MS26Preset` in PresetSystem.swift
- `extension MS26PresetFile` in PresetSystem.swift
- `extension MS26RouterPreset` in RouterMemoryPanel.swift, RouterSetupsMultiCord.swift
- `extension MS26TextSize` in MS26TextSize.swift
- `extension PanelCable` in PanelModel.swift
