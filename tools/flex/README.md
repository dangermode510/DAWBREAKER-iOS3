# tools/flex — Linux checks for transient detection, time-stretch and Follow Tempo

The app only builds for iPad, but the stretch engine is plain Swift. `check.sh` compiles the
app's own files (no copies to drift) with a Swift toolchain on Linux or a Mac:

- `Engine/TransientDetector.swift`, `Engine/StretchEngine.swift`, `Model/FlexTime.swift`,
  `Engine/FlexCache.swift` (plus `ClipBuffer`, lifted out of `Engine/AudioClips.swift`)
- `Tests/FlexSelfTest.swift`: the same check lines the app runs at launch in debug builds

and runs them, then exercises the Follow Tempo render cache with a real run loop (a render
lands, a stale one is cancelled). Off the iPad the FFT is the engine's own Swift radix-2; on
the iPad it is Accelerate's, with the same scaling.

    SWIFTC=/path/to/swiftc ./check.sh

A Swift 6.0.3 Ubuntu 24.04 toolchain works (download.swift.org).
