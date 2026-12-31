#!/bin/sh
# The whole mixer graph on Linux (no Xcode): builds GraphSnapshot (Engine/AudioGraph.swift) with
# the real built-in effects, Q-Sampler, the MIDI player, RenderWorkers and the DSP meter's
# clock and multi-core switch (Engine/DSPClock.swift), plays a small session (an audio track with
# six plug-ins, two MIDI tracks, a sequencer stack of eight lanes, a Drum Buss stack, two sends)
# and checks: its DSP load on one core, DSP by Track timing every channel, multi-core output
# bit-identical to one core, the work the meter counts while spread, and the switch's rules.
# Usage: SWIFTC=path/to/swiftc tools/dspsession/check.sh   (BREAKDOWN=1 prints per-channel ticks,
# FRAMES=64 for small buffers, SESSION_LIMIT=percent; MAIN=other/main.swift builds the same engine
# around another check, e.g. tools/midifx; EXTRA="file.swift …" adds more app sources to it)
set -e
here=$(cd "$(dirname "$0")" && pwd)
A="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${SWIFTC:-swiftc}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$here/../native/swiftc" ;; esac   # links the native C++ core
W=$(mktemp -d)
{ echo "import Foundation"; awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$A/Engine/RealtimeLock.swift"; } > "$W/buf.swift"
sed 's/^import Accelerate$//' "$A/Catalog/Modules/SpectralModules.swift" > "$W/Spectral.swift"
sed 's/^import Accelerate$//' "$A/Engine/FFTConvolver.swift" > "$W/FFTConvolver.swift"
sed 's/^import Atomics$//' "$A/Engine/RenderWorkers.swift" > "$W/RenderWorkers.swift"
sed 's/^import Atomics$//' "$A/Engine/RenderAhead.swift" > "$W/RenderAhead.swift"
sed 's/^import Atomics$//' "$A/Engine/MidiActivity.swift" > "$W/MidiActivity.swift"
# The pieces of model files the engine needs (the rest of those files needs the whole app).
{ echo "import Foundation"; awk '/^enum TrackKind/,/^}/; /^struct TestSignal/,/^}/' "$A/Model/Project.swift"
  awk '/^final class ClipBuffer/,/^}/; /^struct RegionPlay/,/^}/' "$A/Engine/AudioClips.swift"
  # The native audition clip now uses the real editable note model.
  awk '/^struct MidiNote: Codable/,/^}/' "$A/Model/Regions.swift"; } > "$W/model.swift"
{ echo "import Foundation"; awk '/^struct MusicalKey/,/^}/' "$A/Model/Project.swift"; } > "$W/key.swift"
{ echo "import Foundation"; awk '/^protocol StockInstrument/,/^}/; /^extension StockInstrument {/,/^}/; /^protocol StockAutomatedInstrument/,/^}/; /^final class HostClockBox/,/^}/' "$A/Stock/StockPlugins.swift"; } > "$W/stockp.swift"
{ echo "import Foundation"; awk '/^enum InstrumentScale/,/^}/; /^struct TuningSettings/,/^}/' "$A/Model/Settings.swift"; } > "$W/tuneset.swift"
{ echo "import Foundation"; awk '/^enum SendMode:/,/^}/' "$A/Model/SendModes.swift"; } > "$W/SendModes.swift"
awk '/^extension Region \{/{exit} {print}' "$A/Model/MidiControls.swift" > "$W/MidiControls.swift"
# MidiPlan.build(regions:) and InternalMIDI's Track / Session parts need the whole model: left out.
awk '/static func build\(regions: \[Region\]/{skip=1} skip&&/^    }$/{skip=0; next} !skip{print}' "$A/Engine/MidiTrackPlayer.swift" > "$W/MidiTrackPlayer.swift"
awk '/^extension Session \{/{exit}
     /static func sources\(_ tracks: \[Track\]\)|static func choices\(for trackID/{skip=1}
     skip&&/^    }$/{skip=0; next} !skip{print}' "$A/Model/InternalMIDI.swift" > "$W/InternalMIDI.swift"
"$SWIFTC" -O -wmo -swift-version 5 -module-name DSPSession -o "$W/dspsession" \
  "$here/stubs.swift" "$here/atomics_shim.swift" "$here/../cpu/vdsp_shim.swift" "${MAIN:-$here/main.swift}" \
  "$W/buf.swift" "$W/Spectral.swift" "$W/FFTConvolver.swift" "$W/RenderWorkers.swift" "$W/RenderAhead.swift" "$W/MidiActivity.swift" "$W/model.swift" "$W/key.swift" \
  "$W/stockp.swift" "$W/tuneset.swift" "$W/SendModes.swift" "$W/MidiControls.swift" "$W/MidiTrackPlayer.swift" "$A/Model/TrackPlayback.swift" "$A/Model/MIDI2Voice.swift" "$A/Model/MIDI2Note.swift" "$A/Engine/MIDI2Event.swift" "$A/Model/ChordFollow.swift" "$W/InternalMIDI.swift" \
  "$A"/Catalog/Modules/ApprovedModules.swift "$A"/Catalog/Modules/DynamicsModules.swift "$A"/Catalog/Modules/MidiModules.swift \
  "$A"/Catalog/Modules/ModuleBase.swift "$A"/Catalog/Modules/PitchModules.swift "$A"/Engine/PitchCorrection.swift "$A"/Catalog/Modules/TimeModules.swift \
  "$A"/Catalog/Modules/ToneModules.swift "$A"/Catalog/Modules/VisualModules.swift "$A"/Catalog/Modules/FXKit.swift "$A"/Catalog/Modules/FXKit2.swift "$A"/Catalog/Modules/FXAmps.swift "$A"/Catalog/Modules/FXDelay.swift "$A"/Catalog/Modules/FXDrive.swift "$A"/Catalog/Modules/FXFilters.swift "$A"/Catalog/Modules/FXModulation.swift "$A"/Catalog/Modules/FXModulation2.swift "$A"/Catalog/Modules/FXReverb.swift "$A"/Catalog/Modules/FXStrips.swift "$A"/Catalog/Modules/ModuleClock.swift "$A"/Catalog/Modules/ParameterDisplay.swift \
  "$A/Catalog/EffectCatalog.swift" "$A/Catalog/ParameterMap.swift" "$A/Model/Scales.swift" "$A/Model/Immersive.swift" \
  "$A/Model/PunchRecording.swift" "$A/Model/MIDIInputRouting.swift" "$A/Model/DelayCompensation.swift" \
  "$A/Engine/KitCore.swift" "$A/Engine/KitDSP.swift" "$A"/Engine/Kit/*.swift \
  "$A/Engine/AudioGraph.swift" "$A/Engine/MasterPitchMIDI.swift" "$A/Engine/NativeMixer.swift" "$A/Model/SpacesRoom.swift" "$A/Engine/ModulationPlan.swift" "$A/Engine/ModulationCore.swift" "$A/Model/ModSource.swift" "$A/Engine/VectorOps.swift" "$A/Engine/Telemetry.swift" "$A/Engine/AudioProcessor.swift" \
  "$A/Engine/PreviewSynth.swift" "$A/Engine/Sidechain.swift" "$A/Model/AudioTrackInput.swift" "$A/Engine/ImmersiveBus.swift" "$A/Engine/Tuning.swift" \
  "$A/Engine/DSPKit.swift" "$A/Engine/BinauralRenderer.swift" "$A/Engine/Flashback.swift" "$A/Engine/ImmersiveLoudnessMeter.swift" \
  "$A/Engine/WavePeaks.swift" "$A/Engine/ClipMemory.swift" "$A/Engine/ClipPrefetch.swift" "$A/Engine/QuickSamplerDSP.swift" "$A/Engine/QSFreeze.swift" "$A/Engine/NoteName.swift" "$A/Engine/DSPClock.swift" "$A/Engine/RealtimeCalls.swift" $EXTRA
# DSP_OUT=path: keep the program there instead of running it (tools/soundlock builds its mixer part so).
if [ -n "$DSP_OUT" ]; then cp "$W/dspsession" "$DSP_OUT"; else "$W/dspsession"; fi
