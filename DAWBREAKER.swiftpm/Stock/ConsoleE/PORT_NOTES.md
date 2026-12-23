# ConsoleE port notes

First brought in with tools/port_app.py. DAWBREAKER owns this code now: edit it here, never re-port over it. The names below are what the first import renamed.

Source: the Console E app's playground (ConsoleE.swiftpm/Sources/ConsoleEPlayground)
Excluded: ConsoleEApp.swift, StandaloneAudioEngine.swift, AudioBridge.swift

Console E's DSP and parameter definitions remain for the optional stock Audio FX insert (ConsoleEChannelDSP.swift). The mixer-specific processor, UI and mailbox have been removed.

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `ParameterSpec` → `CEParameterSpec`
