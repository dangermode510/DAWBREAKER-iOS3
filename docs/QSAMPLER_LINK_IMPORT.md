# Authorized original media import, Q-Sampler

The generic Link field and Import Link sheet share this importer. A playback page is
not a downloadable original file. The app explains how to use a provider's authorized
original-file export/download, then choose the file from Files or Photos. A previously
imported local sample can still be recalled if readable. The old player extractor is
unlinked from both app manifests; historical vendor code and license remain archived
for boundary tests. No conversion server, credentials, player scripting, access-control
workaround or playback-service traffic is used.

A direct authorized audio/movie URL downloads the supplied original. Redirect confinement,
no cookie/credential forwarding, 20-second request / 180-second resource timeouts, import
size ceiling, and explicit partial-response refusal remain. For unnamed generic download
endpoints only, read up to 32 bytes for a recognized media header; the native decoder
validates the complete file. No webpage/playlist scraping. Existing DNS-rebinding and OS
decoder limitations are not claimed eliminated.

Save the first native audio track as uncompressed 32-bit float PCM WAV with the original
sample rate and channel count (1–8). No extra AAC/MP3 encode or unnecessary 48 kHz/stereo
conversion. Compression already present in the original cannot be undone. Q-Sampler
converts to its playback rate only when needed. A 256 MiB stereo playback budget prevents
compact compressed inputs expanding into huge buffers. Bounded mapped decode, analysis,
transient slicing and atomic adoption preserve old playback until validated, and cancellation
or stale project/source/route/patch results cannot overwrite the sampler. Undo, Redo and
recall reference the same immutable WAV.

Tests: tools/samplelink/check.sh (URL/media/geometry, source order and syntax); on macOS,
tools/samplelinkwav/check.sh (synthetic PCM, AAC and local MOV, native geometry and exact
float copy, direct HTTP response-to-WAV without network, partial/HTML/corrupt/no-audio/cancel
rollback); Full Diagnostics quickSampler (real prepared-link adoption, stale/cancelled
rejection, waveform, audible first slice, undo/redo and persistence). Existing cache,
security, playhead, voice, and UI checks run in scoped Linux CI. Native Apple compilation,
macOS converter tests and an iPad test using the user's authorized original are separate
verification gates; ordinary playback pages are not supported download endpoints.
