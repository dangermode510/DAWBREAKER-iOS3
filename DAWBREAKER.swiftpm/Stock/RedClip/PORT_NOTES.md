# RedClip port notes

First brought in with tools/port_app.py. DAWBREAKER owns this code now: edit it here, never re-port over it. The names below are what the first import renamed.

Source: ../redclip/RedClip.swiftpm
Excluded: RedClipApp.swift, AppRootView.swift, AudioController.swift, Scrubber.swift

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `ParamStore` → `RCParamStore`

## Extensions in this app (check for duplicate members across the module)

- `extension Color` in Faceplate.swift
- `extension Comparable` in ClipDSP.swift
- `extension Param` in Face.swift
- `extension Preset` in FactoryPresets.swift
- `extension View` in Controls.swift, Faceplate.swift

## Removed after the port

The standalone app's help bubbles, first-launch tour, preset menu panel, sample library, song overview view, clip clock panel and the old SwiftUI faceplate (with its layout table) were never shown in DAWBREAKER, whose Red Clip uses its own panel face (Stock/RedClipPanelFace.swift). They were deleted on 2026-12-23.
