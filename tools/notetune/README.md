# tools/notetune — Linux checks for TUNE's note editor

The app only builds for iPad, but the note editor's model, detector and renderer are plain
Swift. `check.sh` compiles the app's own files (no copies to drift) with a Swift toolchain on
Linux or a Mac:

- `Model/NoteTune.swift`, `Engine/NoteTuneDSP.swift`, `Engine/NoteTuneCache.swift`, plus the
  stretch engine they build on (`Engine/StretchEngine.swift`, `Engine/TransientDetector.swift`,
  `Engine/WavePeaks.swift`) and `ClipBuffer`, lifted out of `Engine/AudioClips.swift`
- `Tests/NoteTuneSelfTest.swift`: the same check lines the app runs at launch in debug builds

and runs them, then exercises the render cache with a real run loop (an edit renders, a stale
render is cancelled, the last render keeps playing while a newer one renders).

    SWIFTC=/path/to/swiftc ./check.sh

A Swift 6.0.3 Ubuntu 24.04 toolchain works (download.swift.org).
