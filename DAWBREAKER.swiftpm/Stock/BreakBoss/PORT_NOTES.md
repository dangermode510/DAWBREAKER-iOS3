# BreakBoss port notes

Source: ../breakboss/BreakBoss.swiftpm
Excluded: BreakBossApp.swift, AppAudioHost.swift

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `Biquad` → `BBBiquad`
- `EventQueue` → `BBEventQueue`
- `FaceSlider` → `BBFaceSlider`
- `FaceplateView` → `BBFaceplateView`
- `Handoff` → `BBHandoff`
- `HostTiming` → `BBHostTiming`
- `KnobControl` → `BBKnobControl`
- `MIDIFile` → `BBMIDIFile`
- `MusicScale` → `BBMusicScale`
- `PowerButton` → `BBPowerButton`
- `SampleBuffer` → `BBSampleBuffer`

## Extensions in this app (check for duplicate members across the module)

- `extension Color` in BKHardware.swift
- `extension Comparable` in KnockParams.swift
- `extension EnvironmentValues` in BBMenu.swift, HardwareMenu.swift, SeqControls.swift
- `extension FaceLight` in SamplerPlayhead.swift
- `extension GrooveEvent` in GrooveGenerator.swift
- `extension KitLibrary` in FactoryKits.swift
- `extension KnockController` in FaceplateView.swift, Scales.swift
- `extension KnockFolders` in SampleNames.swift
- `extension Pad` in SequencerView.swift
- `extension PadSettings` in KnockEngine.swift
- `extension SamplerEnvelope` in Sampler.swift
- `extension SamplerSettings` in Sampler.swift
- `extension SeqButton` in SeqControls.swift
- `extension SequencerView` in SequencerFooter.swift, SequencerGrid.swift, SequencerGridGestures.swift, SequencerLeftPanel.swift, SequencerRack.swift, SequencerRollTools.swift, SequencerTopBar.swift
- `extension SoundType` in SoundLibrary.swift
- `extension StockSampleLibrary` in SoundLibrary.swift
- `extension View` in BBMenu.swift, FaceplateView.swift, PadSoundPanel.swift, SamplerView.swift
