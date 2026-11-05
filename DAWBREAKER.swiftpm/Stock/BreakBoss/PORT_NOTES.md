# BreakBoss port notes

Source: ../breakboss/BreakBoss.swiftpm
Excluded: BreakBossApp.swift, AppAudioHost.swift

## Face 2 only (Tyrone, Nov 5 2026)

Inside DAWBREAKER, BreakBoss is only its Face 2 sequencer, with its modes. Face 1 and the
standalone app's extras are deleted here, so a re-port must leave them out:

    --exclude BreakBossApp.swift AppAudioHost.swift FaceplateView.swift FaceplateLayout.swift Tutorial.swift \
        PerformanceView.swift MaterialLight.swift MaterialParts.swift BugCatcher.swift BugLog.swift \
        ScopeAndPads.swift KnobTurn.swift

and must not bring back `Resources/KnockLayout.json` or the Face 1 images (`Plate_<face>`, `rec_blank_`,
`play_on_`, `oneshot_on_`, `loop_off_`, `led_off_`, `clipper_off_`, `Mat*`). What Face 2 still needed from
those files (dropping files on a channel, `place`, `FaceLight`, `PressableArea`, `KnobFeel`, the
resource finder, each mode's light colour) is in `BBFace2Support.swift`, which exists only here: `tools/port_app.py` wipes this folder (and this file), so copy
`BBFace2Support.swift` and this section out first and put them back after. Hand
edits in the kept files: the Face 1 slider and the tutorial overlay are off Face 2; the PATTERN and KIT
panels have INIT, Save As and delete; the gear menu and the control panel's GENERAL page pick the
mode (MODERN / VINTAGE / TEXTURE) and the pads (ONE-SHOT / LOOP); the control panel lost the tutorial,
performance pads, bug report and material test; `BBEditorViews.swift` lost the loop editor and export
sheet (Face 1's); the self-test lost its Face 1 scope check. Nov 5 (Tyrone): the kit decides the mode (`KitLibrary.mode(of:)`; `selectKit` /
`selectUserKit` switch the mode, `selectMode` loads a kit of that mode's bank, the pattern stays); every
mode browses every kit bank and every pattern style (Vintage's kit / pattern filters are gone); Face 1's
bottom-row knob map (`TrackFX.face1`) is deleted. Saved as `patches/breakboss-kit-decides-mode.patch`. Nov 5 later: Face 2's two-finger / trackpad slide moved off
`GridScrollHook` (now taps, right-click and `GridRackScroller` only) to DAWBREAKER's `RollGestures` on the
window (BBSequencerGrid.swift); the rack takes sounds dragged from DAWBREAKER's Library
(`LibrarySound.fromLibrary` in BBFace2Support.swift, `dropOnRack`). Saved as `patches/breakboss-library-drop-two-finger.patch`
(these use DAWBREAKER types, so the app repo needs its own version).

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
