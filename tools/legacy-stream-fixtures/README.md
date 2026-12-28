# Legacy player metadata fixtures (offline, test-only)

This regression suite records behavior of the retired Q-Sampler video-page metadata decoder and format filter in the archived vendor source. It is **not** a stream extractor, downloader, provider integration, player implementation, or app feature. It has no external requests; every URL in the synthetic metadata is an inert `example.invalid` string which is never accessed. No media bytes, scripts, player processing, credentials, or user data are used.

Run on a development computer with Swift and Python: `sh tools/legacy-stream-fixtures/check.sh`. The CI workflow is a Linux-only source regression; it neither builds nor distributes the iOS app and does not link the archived vendor package into app targets.

The fixtures distinguish absent/empty media metadata, invalid format structure, unsupported declared media types, recognized metadata rejected by historical application-format filtering, and native-playability metadata. Valid fictional metadata can be parsed without implying an actual external source is playable. The tests intentionally record the retired implementation's limitations, including its static format ranking. Restricted responses are only decoded into local status metadata; the suite never attempts access.

The actual shipped Q-Sampler Link import accepts authorized downloadable media URLs and user-provided original files. A page link is not itself a downloadable media file. These synthetic results cannot identify a particular real service error without a user's actual diagnostic text, establish availability of an external stream, verify Apple-device AVFoundation behavior, or demonstrate playback. No player or download support is restored by this suite.
