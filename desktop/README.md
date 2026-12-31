# DAWBREAKER desktop audio host (developer preview)

The shared native DSP library builds the **existing** DAWNative C++20 kernels.
The desktop audio host now opens a real user-provided local WAV, plays it through
a physical CoreAudio (Mac), WASAPI (Windows), or PulseAudio/ALSA/JACK (Linux)
output device, and runs its trim, fader, balance and mute through the same
`daw_strip_trim` / `daw_strip_fader_pan` C++ kernels used by the iPad. It has an
interactive console transport, not yet the full DAW graphical application.

## Build

Use the existing Linux/macOS Clang or Windows LLVM+MSVC SDK configuration:

```sh
cmake -S desktop -B build/desktop -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_BUILD_TYPE=Release -DDAW_DESKTOP_PLAYER=ON
cmake --build build/desktop --config Release
ctest --test-dir build/desktop -C Release --output-on-failure
```

Windows (Developer Command Prompt with Visual Studio and ClangCL installed):

```powershell
cmake -S desktop -B build/desktop -T ClangCL -DDAW_DESKTOP_PLAYER=ON
cmake --build build/desktop --config Release
ctest --test-dir build/desktop -C Release --output-on-failure
```

CMake downloads the exact official miniaudio 0.11.22 header only when the player
is explicitly requested. Commit `350784a9467a79d0fa65802132668e5afbcf3777`, SHA-256
`9019743287e443c55e5737a7297f38e5e358561701d6db2d905afb114390c410`.
An already-downloaded header with the same SHA-256 can be provided via
`-DDAW_MINIAUDIO_HEADER=/absolute/path/miniaudio.h`; mismatched files are refused.
No API key, account, commercial library or paid service is needed.
See [third-party notice](THIRD_PARTY.md).
The default `DAW_DESKTOP_PLAYER=OFF` retains the offline DSP/transport build.

## Use

On Mac/Linux run `build/desktop/daw_desktop_player /path/to/your.wav`.
On Windows run `build\desktop\Release\daw_desktop_player.exe "C:\path\to\your.wav"`.
Developer CI artifacts can also contain this unsigned console executable. They
are not signed/notarized installers or the full app.

The program starts stopped with its fader at −12 dB; set a comfortable system
volume first. Use these commands in the console:

- `play`, `pause`, `stop` (rewinds), `seek 2.5` (seconds).
- `fader -6`, `trim 3`, `balance -0.5`, `mute`, `unmute`.
- `status` reads the callback's real cursor and last-block peak in dBFS.
- `quit` stops/uninitializes playback before releasing audio data.

Supports one mono or stereo RIFF/WAVE file: PCM 8/16/24/32 or IEEE float32,
including matching WAVEFORMATEXTENSIBLE PCM/float, 8–192 kHz. Invalid layouts,
truncated chunks, nonfinite/extreme float files and decoded stereo data larger
than 256 MiB are refused. Imports decode before opening the audio device,
preserving sample rate and source content (mono duplicates to stereo).
miniaudio negotiates the hardware format and converts as necessary at that
boundary; the playback engine itself remains in the original clip rate.
Transport discontinuities and end-of-file apply a short (up to 5 ms) declick;
native mixer parameters have 8 ms glides. Positive gain can exceed full-scale;
the meter shows the native output before physical-device clipping.

The fixed-size command queue is single-producer/single-consumer. Commands
apply at the next device callback, not via GUI-thread mutation of audio state.
The callback does no dynamic allocation, file reads, locks, or logging in our
code; it processes the existing DSP in blocks of at most 256 frames. Imported
audio is immutable until the device is shut down. The player refuses an
unavailable real backend (no fake silent/null backend). This is playback only,
not a recording device, editing timeline, or complete audio-graph host.

## Verification

`daw_desktop_smoke` runs the existing mixer/send test. `daw_desktop_playback_test`
uses synthetic WAV files and the actual native trim/fader/balance kernels to test
PCM/float preservation and refusal behavior, transport/seek/EOF, declicks,
mixer response, exact callback partition invariance, queue bounds and concurrent
command submission. `daw_desktop_player_help` exercises the compiled player
without opening a device. Hosted CI tests compilation on Linux, Intel Mac and
Windows; it cannot validate actual audio output. Apple silicon, real Mac/PC
devices, route changes, Bluetooth and latency/listening require separate testing.

Windows LLP64 makes C++ long 32 bits; all transport positions and queue
counters are fixed-width, and each native strip call is bounded to ≤256 frames
before converting to long. Never serialize raw structs or pointers into a project.
Other native APIs still need an ABI audit before a full desktop host integrates.

## What still needs building

1. Share the native DSP and portable project/session model, keeping stock IDs
   and exact sound-lock and real-time tests. Complete fixed-width ABI migration
   and portable file, FFT and threading paths. No duplicated effects.
2. Actual macOS GUI: transport controls, projects/recall, arrangement, piano roll,
   sequencer, mixer, plugin faces, menus/keyboard, sandbox permissions, CoreMIDI
   and AU hosting. Adapt UIKit-only interactions to AppKit; preserve iPad targets.
3. Actual Windows GUI: the same project and editing workflow, WASAPI recording,
   MIDI/UMP, graphics, and VST3 host with isolation; ASIO where appropriate.
   AUv3 binaries cannot run natively on Windows.
4. Cross-platform project compatibility, stable automation and undo. Keep
   missing third-party plugin state and offer bounce/freeze; no silent replacement.
5. LIVE encrypted collaboration across iPad, Mac and Windows, with real asset
   transport and separate-network validation before offering public service.
6. Signed/notarized distributables, Apple silicon and Windows x64 device checks,
   sample rate/route transitions, latency, CPU and visual performance.

The player is a real compiled audio-device console, **not** the requested full
DAW desktop edition yet. No Mac/Windows device or complete-app parity is claimed.
