# DAWBREAKER desktop foundation

This folder builds the **existing** DAWNative C++20 audio kernels as a standalone static library and runs a mixer/trim/send/mute smoke test. It is not a working DAW application or a Mac/Windows audio device host.

Build and test on desktop with Clang:
```sh
cmake -S desktop -B build/desktop -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_BUILD_TYPE=Release
cmake --build build/desktop --config Release
ctest --test-dir build/desktop -C Release --output-on-failure
```
On Windows, use installed LLVM Clang with a correctly configured Windows SDK/MSVC C++ standard library and test the same code with clang-cl. Windows LLP64 makes C++ long 32 bits; audit and migrate all cross-language ABI lengths/indices and masks to fixed-width types **before** attaching a Windows app host. Never serialize raw structs or pointers into DAWBREAKER projects.

## Order of work

1. Shared DSP: keep the exact existing kernels, full sound-lock and real-time tests. Expand portable Swift/C++ core and abstract Accelerate/Apple threading. Fixed-width ABI and stable parameter IDs. No duplicated effects.
2. Native macOS: share Swift project/session logic and UI where possible; adapt UIKit-only interactions to AppKit, window/menu/keyboard commands, CoreAudio/CoreMIDI, sandbox file selection, AU hosting and Metal. Validate real devices and project reopen. Do not rename or override iPad targets.
3. Native Windows: choose an audited C++/native UI layer, device backend (WASAPI and ASIO when available), MIDI/UMP, graphics, portable file/codec/FFT/threading/network support, VST3 host with crash isolation. Port the full graph and editors only after DSP parity. No claim that AUv3 binaries can run on Windows.
4. Cross-platform compatibility: retain one project format, stock plug-in IDs, undo and automation. Resolve missing third-party plug-ins without dropping saved state; bounce/freeze alternatives. No silent replacement.
5. LIVE: same secure invitation and encrypted protocol across iPad, Mac, Windows; verify cross-network audio and project asset transfer before public launch.
6. CI: Apple silicon and Windows x64 compile/smoke, sound-lock, project recall and round-trip, render latency/CPU, 60/120Hz UI and actual device testing. Separate signed Mac/PC distributions; iPad TestFlight continues independently.

The initial Linux Clang compile of all 16 native DSP translation units is proof of a portable core foothold, not desktop feature parity.
