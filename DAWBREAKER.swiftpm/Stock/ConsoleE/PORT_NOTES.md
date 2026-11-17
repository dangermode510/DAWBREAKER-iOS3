# ConsoleE port notes

First brought in with tools/port_app.py. DAWBREAKER owns this code now: edit it here, never re-port over it. The names below are what the first import renamed.

Source: ../sslconsolee/Playgrounds/ConsoleE.swiftpm/Sources/ConsoleEPlayground
Excluded: ConsoleEApp.swift, StandaloneAudioEngine.swift, AudioBridge.swift

Only Console E's sound is kept: the DSP (CEChannelStripDSP.swift), its parameters
(CEConsoleParameters.swift) and the parameter mailbox (CEAudioBridge.swift). They run the
Console E strip on every channel (Stock/ConsoleEStock.swift, UI/AltConsoleE.swift). Console E
is no longer a plug-in, so its faceplate, preset browser and strip model were removed.

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `ParameterSpec` → `CEParameterSpec`
