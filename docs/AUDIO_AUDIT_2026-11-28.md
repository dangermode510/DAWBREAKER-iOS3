# Audio and KARATE import audit — 2026-11-28

Status: source changes implemented; Apple build and device acceptance pending. This is a targeted audit of input buffering, sampler playback, source handoffs and import. It does not establish that the entire DAW is free of clicks, dropouts or concurrency bugs.

## Confirmed source findings and changes

| Area | Finding | Change | Verification still needed |
| --- | --- | --- | --- |
| Input ring | Every sample advanced modulo capacity; monitor trim and pop acquired the lock separately. | Preallocated channel storage, at most two contiguous copies per channel, combined trim/read try-lock. | Monitor and punch tests; recording under load. |
| Input bounds | An oversized callback could offset to the last input sample and request a longer render. | Split at the input-capacity boundary; later blocks disable monitoring and supply a silent sidechain. | Device callback stress and Address Sanitizer in a test build. |
| Loop playback | Wrap span excluded the last sample; fractional interpolation could read the next chop. | Use the full region length, clamp interpolation to the region, blend discontinuous seams in both directions. | Native loop regression and listening at different pitches. |
| Pitch cost | Each voice recomputed an exponential per render chunk. | Cache the voice ratio at note-on and evaluate bend once per render call. | CPU comparison on identical sessions. |
| Source lifetime | Retaining only four recent objects could evict the DSP's active source during a publication burst, causing its later release on the audio thread. | Retain the completed handoff, the in-flight handoff and newest pending object. Retire unseen/replaced requests on the publishing thread. At most three retained entries. | Native burst-handoff test and allocation instrumentation. |
| Automation | Every mailbox pull copied the entire automation display even if it had not changed. | Copy only after a mask or automated value changes. | Native readout and automation regression. |
| Analysis memory | Transient detection materialized up to ten minutes of decimated mono samples. | Read decimated samples as needed; reuse the three-minute key-analysis prefix. Tempo still uses at most ninety seconds. | Native onset-parity and memory profiling. |
| Source replacement | Old pitch/time jobs could complete after a new source started loading. | Invalidate their generation on source load; skip superseded queued loads before decoding/analysis. | Rapid import and key/sync changes. |
| Auto-chop | Sparse onsets could leave fewer than sixteen usable regions. | Preserve detected cuts when possible; fill missing pads by subdividing the largest gaps, retaining minimum lengths. | Native cut-boundary tests and musical source review. |

No buffer-size preference, audio-session category or plug-in latency compensation has been changed. These edits add no lookahead to pad playback. The short seam blend modifies samples at a loop edge; it is not a delay line. Sources shorter than 64 frames cannot provide sixteen distinct four-frame regions.

## Import behavior

1. In KARATE SAMPLER, open IMPORT LINK, paste a supported video URL and choose Import and chop.
2. YouTubeKit 0.4.10 resolves the public streams locally. The importer prefers the highest-bitrate M4A audio-only stream and falls back to a low-resolution playable MP4 containing audio. This keeps video transfer out of the common path. No third-party conversion server is configured.
3. A URLSession download writes to a temporary file. Input size is bounded by the app's existing audio-import limit. AVFoundation reads only the first audio track, resamples to 48 kHz stereo and writes 24-bit PCM WAV in blocks of at most 8192 frames. Decoded output size is also checked.
4. A completed WAV is moved into the normal sample folder, then handed to the existing background analyzer and sample loader. Failed or cancelled conversions remove partial files and leave the prior sample in place.
5. The analyzer estimates BPM and key, selects transient cuts and fills bank 1's sixteen pads. Pad mode is selected; the existing MIDI mapping is notes 48–63. Manual trim, BPM correction and other banks remain available. A repeated link can reuse its saved WAV and re-chop it.
6. Reopen IMPORT LINK and use Share current WAV to export the audio. An extraction failure offers Files/Photos original-media import in the same sheet.

Only videos the producer owns or has permission to sample are intended for this workflow. Private/login-only videos are not implemented. Stream extraction depends on the source service and may need maintenance as it changes. Converting a compressed source to WAV does not restore information already lost in its original encoding. BPM/key estimates can be ambiguous, especially for silence, speech, changing tempo or changing key; neither is guaranteed.

The package is pinned in both build manifests. Its MIT license is bundled in Resources/YouTubeKit-LICENSE.txt. It adds import-time extraction code; it is not invoked by the render callback. Actual download success, binary-size impact and peak device memory have not been measured.

## Verification record

Completed in this environment:

- Source review of the changed paths and the pinned extractor's public API.
- `git diff --check`, shell syntax for `tools/karatewav/check.sh`, and XcodeGen YAML parsing.
- An independent Python model matched a FIFO reference over 81,600 randomized stereo-ring operations.
- An independent boundary model checked 2,000 callback partitions without reading beyond available input.
- An independent loop-seam model preserved the full period in both directions and reduced the test ramp's maximum adjacent jump to about 0.0208.
- Import gap-fill models produced distinct playable cuts for short, sparse and long sources.

The Python models test the arithmetic, not the compiled Swift application. They are not CPU, audio-device or concurrency measurements.

Added native coverage (not run here):

- `tools/chop/check.sh --cpu`: loop continuity/period in both directions, sixteen playable cuts, streamed-onset parity, automation readout clearing and source-handoff lifetime under publication bursts.
- `tools/monitor/check.sh`: ring wrap, overflow, underflow and stereo ordering; existing monitoring cases.
- `tools/punch/check.sh`: existing recording/punch regressions affected by ring changes.
- `tools/karatewav/check.sh` on macOS with ffmpeg: 44.1-to-48 kHz conversion, stereo 220/440 Hz tones, duration, 24-bit output, no-audio rejection and partial-file cleanup.
- Unsigned Release iPad build using the generated Xcode project, including both new Swift files and the extraction package.

No Swift/Xcode compiler is installed in this Linux workspace. The candidate branch's build checks have not started, and the build dashboard returned an empty page. No Apple build or TestFlight upload is claimed by this audit.

## Remaining findings

| Priority | Finding | Required follow-up |
| --- | --- | --- |
| High | `RenderAhead.waitForWorker()` can spin without a bound during handback. | Redesign the ownership transfer so an overdue worker cannot stall the callback. A timeout alone is unsafe because both threads could then mutate the same DSP. Stress with stalled workers before changing ownership rules. |
| Medium | Input ring try-lock contention can still drop input or zero-fill a block. | Measure dropped/zero-filled frames under recorder load; evaluate an SPSC ring with recording/drain semantics preserved if contention is material. |
| Medium | File-mapped decode can fall back to a full-memory buffer after disk/mapping failure. | Check space before large imports and consider explicit failure instead of unbounded fallback. Profile long sources on supported devices. |
| Unverified | Full DAW real-time behavior and third-party plug-in combinations. | Test automation, graph rebuilds, monitoring, record, seek and cycle with representative sessions at 64/128/256 frames. |

## Device acceptance

- Import an owned public watch URL, short URL and Shorts URL. Verify the WAV opens in another audio app and duration/channel content matches the source. Check malformed links, an unavailable video, network loss and retry.
- Import a local MP4/MOV and audio file; reject a video with no audio. Cancel during download and conversion, including a Photos/iCloud transfer. Verify no partial WAV is selected and the previous pads still play.
- While importing, load a different sample; the earlier job must not replace it. Import A, start B, then re-import A. Change key and sync during the sequence; no old render may return.
- Verify BPM/key on known-tempo/key references, correction controls, all sixteen pads and MIDI notes 48–63. Reopen the project and export the WAV.
- Audition normal/reverse/looped chops across pitch ranges, note-off, choke, voice stealing, sample replacement, seek and cycle boundaries. Listen and inspect a captured waveform for discontinuities.
- On the target iPad, compare the same session before/after with 64/128/256-frame buffers. Record render callback p95/p99/max time, deadline misses, CPU, peak resident memory and measured round-trip monitoring latency. Keep imported-sample analysis out of the render callback and confirm no source-buffer deallocation occurs there during rapid edits.

Do not describe this change as click-free or ultra-low-latency verified until these native and device checks pass.
