# Projects › Import: project interchange

The existing Import button opens Files. A foreign source is read locally and prepared in a
private temporary package, not in the current project. The compatibility sheet identifies
the format, track/clip/note counts and the limitations encountered. Cancel discards the
temporary package. Create Imported Tape commits a fresh named project with individual media
copies, then selects the new tape (OPEN PROJECT is still required). The original file is
never edited. A copy failure after preview cancels the whole commit and rolls back any
newly copied media. Existing native .dawbreaker and project-package behavior remains.

## Supported scope

| Source | Readable now | Limitations / workflow |
|---|---|---|
| DAWproject 1.x .dawproject ZIP | XML arrangement, audio/note tracks, nested clip windows, editable MIDI note timing/velocity/channel, opening BPM/meter, basic mixer volume/pan/mute/solo, destination bus links, linear volume/pan automation, embedded mono/stereo media, basic audio warp map and fades | Complex timelines, scenes, foreign devices, sends, tempo maps, mixed-content lanes and unsupported loop/curve semantics generate warnings; no recreation of original plugin sound. |
| Ableton Live .als | Gzip XML Arrangement events, track/return/group names, MIDI notes/timing/velocity/probability, audio spans/collected references, opening tempo and meter, mixer controls, group routing, volume/pan automation, compatible warp-marker maps | Designed against reported Live 11/12 XML structures. Actual vendor-generated files and additional legacy versions must be compared before declaring compatibility. Session View, clip envelopes, device state, unsupported routing/warps and tempo changes are not restored. Choose the entire collected project folder to include its audio. |
| FL Studio desktop .flp, collected folder or zipped loop package .zip | Recognized FLhd/FLdt project events; common 32/60/80/88-byte playlist layouts and 24-byte pattern-note records; PPQ, opening BPM/meter, placed pattern notes and basic channel/playlist audio references | Experimental/partial; synthetic tests cover layouts associated with pre-21, 21–24, 25 and 26, not a real corpus of all releases. Unsupported versions/record layouts fail safely. Original mixer inserts, clip flags, audio trim/stretch, per-note expression, automation, proprietary instruments, and unused patterns are not reproduced. First recognized Playlist only. |
| Standard MIDI .mid/.midi/.smf/.kar/.rmi | Existing MIDI parser; editable tracks/notes, controller data, initial tempo and meter | Later tempo and meter changes reported; no original instrument sounds, Type 2 independent sequences require separate files. |
| Aligned rendered stems + optional MIDI folder/ZIP | Every supported mono/stereo audio export starts at bar 1, exact duration from the audio header, copies are unmodified; MIDI supplies opening tempo/meter if available. | User must export every stem from the same song start. No claim of reconstructing original clip boundaries or plug-ins. Without MIDI the default is explicitly reported as 120 BPM. |
| FL Studio Mobile .flm | Not native | Export a desktop FLP for partial Playlist import, or aligned stems plus Standard MIDI. Mobile proprietary instrument/FX state does not translate. |
| Logic Pro .logicx package, collected project folder or ZIP | Experimental direct package reader: active alternative, recognized object formats 1/2, original arrangement/region origin, editable MIDI notes and loops, audio source frame trims, opening tempo/meter, recognized mixer fader/pan/mute/solo and resolvable aux destinations | Synthetic fixtures validate the format facts, not an exhaustive vendor release corpus. Take folders/comp state, Flex, fades, plugin state, automation, markers, sends, complex routing, pre-bar-1 regions, later tempos/metres and unknown origins explicitly omitted or reported. Unknown layouts: export aligned stems plus Standard MIDI. |
| Pro Tools .ptx, legacy .ptf/.pts | Experimental direct reader of recognized format revisions 8–12: explicit audio source table + region definitions + sample placements, trims, matched interleaved stereo lanes and editable MIDI placement records | Synthetic modern revision 12 fixtures (96 kHz); older revision fields are format observations, not an exhaustive vendor corpus. Tempo/meter unavailable: 120 BPM with sample-time audio alignment and musical MIDI beat positions reported. No inserts, sends, original mixer, automation, fades, Elastic Audio or unknown layout guessing. Choose whole session folder for Audio Files. |
| AAF .aaf, single collected folder or ZIP | Experimental direct MS-CFB reader (v3/512-byte or v4/4096-byte sectors), a single composition with explicit audio TimelineMobSlots, SourceClip/Filler sequences, master/source UMID + slot references, exact PCM sample trims and sample-time placements. Linked mono/stereo PCM media is matched by a unique collected filename only; small embedded raw little-endian 16/24-bit PCM is staged as uncompressed WAV. | Limited, not all AAF exporters or essence encodings. Nonzero origins, multiple compositions, ambiguous/channel-mapped or nonterminal source chains, transitions, effects/operation groups, selector/compound audio, non-PCM or WAV/AIFC descriptors, unsupported embedded codecs and other media are not restored. Unsupported tracks are explicitly skipped rather than guessing positions; malformed structures cancel the import. Timing uses fixed 120 BPM and 4/4: no source tempo/meter, timecode, fades, mixer, or plug-in claim. Choose the full collected folder for linked media. |

Unknown/unavailable plugin states are not executed, copied, or silently mapped to a substitute
plugin. MIDI regions remain editable and the original instrument slot is not fabricated.
Missing referenced audio is represented through the existing offline media/Relink path
without local bookmarks or authority over any device file. A direct .als/.flp file picker
does not grant access to its neighboring files; select a collected folder or package instead.

## Format sources and engineering boundaries

- DAWproject open specification: <https://github.com/bitwig/dawproject>
- Ableton XML schema notes (independent observations, not an official interchange guarantee):
  <https://github.com/vividfeverdreams/ableton-warp-grid/blob/main/references/als-format.md>
- FL file event framing and observed widths:
  <https://github.com/demberto/PyFLP/blob/master/docs/architecture/flp-format.rst>,
  <https://github.com/demberto/PyFLP/issues/108>,
  <https://github.com/dawhubapp/flpdiff/blob/main/docs/fl-format/fl25-event-format.md>.
  Only factual binary structures were consulted; no third-party parser source or licensed
  code is incorporated.
- Logic and Pro Tools format observations: <https://github.com/Evilander/logic2ableton>
  (MIT Copyright 2025 evilander, attribution and license in docs/licenses/logic2ableton-MIT.txt).
  Independent bounded Swift implementations; no Python runtime, source audio, commercial
  session content, or LGPL/GPL code included.
- FL bundled ZIP and desktop/mobile exports:
  <https://www.image-line.com/fl-studio-learning/fl-studio-online-manual/html/fformats_project.htm>,
  <https://www.image-line.com/fl-studio-learning/fl-studio-mobile-online-manual/html/plugins/FL%20Studio%20Mobile_HomePanel.htm>.
- Logic for iPad audio-track and MIDI exports:
  <https://support.apple.com/en-ke/guide/logicpro-ipad/lpip1f5dd156/ipados>,
  <https://support.apple.com/en-qa/guide/logicpro-ipad/lpip53ffa1a7/ipados>.
- AAF object model and little-endian compound storage: [AAF Object Specification](https://aafassociation.org/specs/object_spec.html),
  [Microsoft MS-CFB](https://learn.microsoft.com/openspecs/windows_protocols/ms-cfb/53989ce4-7b05-4f8d-829b-d08d6148375b).
  Independently generated synthetic interoperability fixtures use [pyaaf2](https://github.com/markreidvfx/pyaaf2)
  1.7.1 with the public property and index layouts documented by its source.
  No pyaaf2 implementation or Python runtime is incorporated into the app.
  `tools/projectinterchange/build_aaf_fixtures.py` reproduces the tiny original synthetic sessions.
- Pro Tools AAF export:
  <https://apps.avid.com/ProToolsHelp/versioncurrent/enu/Content/Pro%20Tools%20Reference%20Guide/Part3_Sessions_Projects_Tracks/Exporting_Pro_Tools_Tracks_as_AAF_or_OMF.htm>.

Next compatibility milestones need actual user-owned fixture projects (with permission) for
each release, especially Ableton, FL Studio, Logic, Pro Tools and AAF exporters, and trustworthy
binary layouts for native FL Studio Mobile .flm. Current AAF fixtures exercise simple audio
arrangements, not commercial vendor-generated projects or the full AAF class dictionary.
Measure clip starts/offsets to one sample, MIDI ticks, audio warp maps and route/automation
parity after reopening. Never substitute undifferentiated raw audio assets for timeline data.

## Security, testing and resource budget

Bounded archive reader: ZIP member count 4096, XML decompression 32 MiB, individual archive
media 512 MiB, total archive/media 2 GiB. Stream-copy extracted media in bounded chunks; never
extract arbitrary paths. Reject path traversal, symlinks, case-folded duplicate ZIP members,
encryption, ZIP64/multidisk, conflicting member headers, length and checksum mismatch. XML
rejects NUL/non-UTF-8, DTD/entity declarations and external entities, and enforces depth, node,
attribute and nested-expansion limits. Source paths are identifiers only; unique filename
matching is scoped to a chosen folder/archive. A selected folder is enumerated with a file
count/depth bound and no symlink descent. AAF metadata and embedded essence are capped at 32 MiB per selected AAF and 32 MiB total staged
embedded WAV data. The CFB reader validates sector geometry, bounded FAT/DIFAT/miniFAT chains,
directory sibling trees, property/index sizes, UMID set identity, source-slot chains and PCM
frame bounds. Foreign network locators are never opened or used as paths; only their safe leaf
names may resolve in a selected folder. Distinct linked sources with an ambiguous basename
are refused. Collected file sample rate, channels and length must match the descriptor before
the media is adopted; otherwise the region remains offline. No external code or network access.
Native model integrity validation runs before writing; project readback is required before
showing a preview. Copy/commit uses the existing
ProjectStore with an additional strict package-media guard.

Run sh tools/projectinterchange/check.sh for synthetic archive, malformed input, Ableton,
DAWproject, FL, Logic, Pro Tools and actual synthetic AAF record fixtures. The AAF tests verify
v3/v4 CFB, exact 24-bit stereo bytes, linked locator containment, explicit UMID/slot chains,
sample trims and filler positions, unsupported slot disclosure, FAT corruption and cancellation. It compiles actual portable Swift sources. Native
ProjectInterchangeSelfTest additionally exercises the same package preparation, typed
model, audio header, strict commit, editable note and save/reopen path on device, including
an embedded AAF that must reopen with the correct editable clips and source sample offsets. The user
should run the native diagnostic and compare actual project imports on an iPad. Linux checks
do not substitute for Xcode compilation or native AVFoundation/File provider tests.
