# ConsoleE port notes

First brought in with tools/port_app.py. DAWBREAKER owns this code now: edit it here, never re-port over it. The names below are what the first import renamed.

Source: ../sslconsolee/Playgrounds/ConsoleE.swiftpm/Sources/ConsoleEPlayground
Excluded: ConsoleEApp.swift, StandaloneAudioEngine.swift, AudioBridge.swift

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `ChannelStripView` → `CEChannelStripView`
- `FaceButton` → `CEFaceButton`
- `ParameterSpec` → `CEParameterSpec`
- `SettingsPanel` → `CESettingsPanel`

## Extensions in this app (check for duplicate members across the module)

- `extension EnvironmentValues` in ChannelStripView.swift
- `extension FaceplateArt` in FaceplateStretch.swift
- `extension View` in ChannelStripView.swift
