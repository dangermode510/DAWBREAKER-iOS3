# tools/perf — Linux checks for the mixer's vector maths

The app only builds for iPad, but the realtime pieces that the 100-track performance pass changed
are plain Swift. `check.sh` lifts them straight out of the app's sources (no copies to drift),
compiles them with a Swift toolchain on Linux (or a Mac), and checks them against the per-sample
code they replaced, then times both:

- `Engine/VectorOps.swift` (the plain-loop fallback; on the iPad the same calls are vDSP)
- `ChannelNode.mixRegion` from `Engine/AudioGraph.swift` (region playback in vector runs)
- `RegionPlay` / `ClipBuffer` from `Engine/AudioClips.swift`

    SWIFTC=/path/to/swiftc ./check.sh

The CPU target itself (100 tracks under 10 % of one core) is measured on the iPad:
Settings › General › Stress Test.
