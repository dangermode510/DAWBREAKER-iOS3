# DAWBREAKER LIVE — first two-iPad proof

This proof is intentionally a **private, new tape**, not general DAW project sharing. Both
peers render locally. It does not transfer audio files, microphone input, complete projects,
sample libraries, AUv3 plug-ins, settings, or existing user projects. MIDI clips on a single
MS26 track (fixed original INIT patch and polyphonic mode, not the local device's last-used voice mode), TRIM Output and Play/Stop/Seek are supported. Ordinary clips, notes, trim,
loop/mute, names and lengths are lossless; controller data, MIDI take folders, region effects,
other instruments/plugins, routing, tempo changes, Cycle and recording are outside this
milestone. The proof uses 120 BPM and straight 4/4. Unsupported committed edits stop sharing
and keep the local tape; do not use unsupported controls to establish sonic parity.

## Validation (two devices, same Wi-Fi, same signed build)

1. Back up an existing tape. On **iPad A** open any tape and open its project-name menu →
   DAWBREAKER LIVE… → Host new proof. Allow Local Network. A new uniquely named LIVE tape opens;
   the previous tape stays saved. Give its room and six-digit code only to the intended guest.
2. On **iPad B**, project-name menu → DAWBREAKER LIVE… → Find nearby room. Select A's room,
   enter the code and Join. Incorrect code must not connect. B opens its own new local tape
   after receiving the host snapshot. The host first reports connected/synchronizing, then both panels report one synced peer after the guest's explicit readiness acknowledgement.
3. On A tap Add a test note clip, then Close. B sees the same clip and note without switching
   projects. With one MIDI region on LIVE MIDI, play from beat zero on A; both hear the MS26.
   Stop on B; both stop. Seek to the clip on B and play. Repeat with the devices reversed.
   Use wired loopback or simultaneous video/audio capture to measure onset skew in milliseconds;
   do not infer timing from moving playheads alone. Target ≤ one audio buffer plus app scheduling
   in a quiet local LAN; this is a target to measure, not a demonstrated result.
4. On either iPad create another ordinary MIDI region on LIVE MIDI and draw one original
   note in Piano Roll, then move its pitch/time and adjust velocity. The remote arrangement
   and note editor reflect the committed changes. On playback both render the changed note.
5. On the LIVE panel tap Open TRIM. Use the existing OUTPUT knob on A: B's knob follows,
   and playback level changes. Reverse roles, drag and release rapidly, and verify the
   final exact value. Up to 30 knob updates per second plus the final gesture; no audio
   streaming or extra audio-path buffering is involved.
6. A creates a clip; B creates another. Undo only the local clip on A: B's clip remains on both.
   Redo. B changes A's clip, then A undoes its earlier edit: B's version must survive.
   A turns TRIM, B changes that same knob; A undo must not overwrite B's value.
   Simultaneous edits on the same clip are host-ordered; stale whole-clip requests are refused
   and the guest receives a current snapshot. Different clips should not conflict. While A
   drags an unrelated clip, B edits another: A's visible drag stays under the finger but only
   the committed region data reaches the engine; cancelling the drag fits the model to the
   already-published engine state. Also send a stale X edit and valid independent Y edit in
   rapid succession from B; resync must keep Y and its local undo.
7. Disable Wi-Fi temporarily on B, then reconnect. Both stop; late scheduled PLAY is cancelled.
   On B re-open LIVE, select the same room/code again. Verify one copy of each clip, exact TRIM,
   stopped transport and no duplicate events. Unacknowledged disconnected edits remain in
   their saved local tape; a rejoin creates a fresh copy if necessary. An app relaunch or new
   partner needs a new room. No offline merge.
8. Leave LIVE on both; normal project opening, editing, undo and playback must be unchanged.
   Open the tape from step 1 and verify its clips, sound, IDs and save date. Check the app's
   diagnostics for audio overruns, callback load and UI responsiveness with LIVE enabled vs off.
   Record actual sample rate, I/O buffer, missed buffers, median/p95 transport skew and
   round-trip delays. Repeat after locking/unlocking, backgrounding and resuming each iPad.
9. Try long room list, invalid code, unavailable LAN permission, connection timeout, narrow
   Stage Manager window, repeated Leave/Host and room abandonment; the panel stays closable,
   known state is displayed and prior projects remain safe.

## Architecture and boundaries

* `LiveLANProtocol.swift` is Foundation-only: length-limited tagged messages, bounded clip/note
  data, stable UUIDs, per-sender sequence watermarks, bounded last-writer ownership, host-ordered
  revisions, conditional whole-clip patches, duplicate rejection, snapshot repair with replay
  of later unprocessed requests, and best-RTT monotonic clock offset.
* `LiveLANLink.swift` is the replaceable discovery/transport adapter. MultipeerConnectivity
  supports the existing iPadOS 16 floor and requires encrypted MCSession messages. Apple's
  newer SDK marks this framework deprecated; it is deliberately isolated for this LAN proof.
  Production networking should migrate to Network.framework, authenticated identities,
  secure invitation tokens, a version negotiation and reconnect/session ownership policy.
  A code never appears in nearby discovery or pre-encryption invitation context. The selected
  peers exchange domain-separated HMAC proofs with fresh nonces after the encrypted link connects,
  and ambiguous duplicate room IDs are not selectable. The six-digit code is deliberately
  low-entropy proof-level consent for a trusted LAN, not resistance to a malicious paired peer
  or production authentication. No service is hosted outside the local nearby-device network.
* `Session+LiveLAN.swift` owns the main-thread lifetime and projection. Accepted MIDI edits
  reuse Session.commit and AudioEngine.apply. TRIM reuses Session.setParameter and its
  audio mailbox. Remote changes patch only their targets into local undo/redo and gesture
  snapshots, not a global undo stack. A later peer edit of the same whole clip supersedes
  earlier local history for that target. The exact canonical fingerprint keeps all stored
  sound-affecting fields except shared targets (and explicitly local view metadata/listening
  level); unsupported project settings, recording, offline rendering and global bypass leave
  the proof before applying locally. No network work enters a real-time callback.
* Transport start is scheduled 180 ms ahead on host monotonic time, after a four-sample
  clock exchange. Late receipt catches up in beat time. Devices retain independent audio
  hardware clocks; sample-accurate/long-run synchronization is not established.
* This milestone intentionally does not merge arbitrary existing projects, synchronize live
  audio or streams, automate account login, collaborate over the Internet, or claim device
  latency. The focused Linux check covers the wire/host rules and real stored model bridge;
  signed iOS build, on-device UI/engine interaction and physical audio/latency measurements
  remain required. Do not deploy to TestFlight without the owner's separate request.

## Multi-track MIDI copy milestone

The explicit **Host multi-track MIDI copy** option makes a separate proof tape from a
4/4 project with 2–8 ordinary MIDI tracks. The original tape is saved first. It
keeps the source track IDs and names/order, clip and note IDs, tempo, and supported
direct-stereo mixer controls (input trim, fader, pan, mute, solo, stereo-pan mode
and width). Every lane uses the same fresh stock INIT synth and stock TRIM, not
the source instrument or arbitrary plug-in state. Only the original first-track
TRIM Output is a shared plug-in parameter. All advanced source project settings,
MIDI/effect chains, original instruments, audio files, and automation remain local.
The proof refuses unsupported region fields, sends, non-stereo output, frozen
tracks, sequencer/stack lanes, internal MIDI routes and invalid/oversized data.
It also refuses an entirely empty source; the ordinary new proof and selected
single-track copy remain available.

The manifest pins the shared track list and explicit clip destinations. New
multi-snapshot wire cases prevent older peers from silently ignoring additional
tracks. There are bounded clip/note/track budgets across the entire copy. Each
per-track mixer edit is committed at the end of the control gesture; an atomic
conditional before/after delta and last-writer table support local undo and
conflict recovery without deleting an independent edit on a different track.
Clip moves between shared lanes preserve identity. Unsupported topology or
plug-in edits end collaboration and keep the changed tape locally.

Run the existing Linux Foundation test with the actual authority and Session
coordinator at `sh tools/livelan/check.sh`. The fixtures cover source-save and
routing refusals, exact multi snapshots in both transports, cross-track moves,
mix conflicts, reconnect prediction and local undo preserving peer-owned moves.
Native archive and two-device playback/gesture tests are still required. This
is not full DAW project synchronization or a general audio-sharing feature; no
new network permissions, cloud service or billing changes are needed for Nearby.
