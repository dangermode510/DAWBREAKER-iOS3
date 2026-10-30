# RedClip port notes

Source: ../redclip/RedClip.swiftpm
Excluded: RedClipApp.swift, AppRootView.swift, AudioController.swift, Scrubber.swift

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `ParamStore` → `RCParamStore`

## Extensions in this app (check for duplicate members across the module)

- `extension Color` in Faceplate.swift
- `extension Comparable` in ClipDSP.swift
- `extension FaceModel` in RedClipPresetMenu.swift
- `extension HelpTopic` in HelpTour.swift
- `extension Param` in Face.swift
- `extension Preset` in FactoryPresets.swift
- `extension View` in Controls.swift, Faceplate.swift, Help.swift, RedClipPresetMenu.swift
