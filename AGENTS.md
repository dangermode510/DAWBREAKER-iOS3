# DAWBREAKER — Mandatory engineering instructions

Owner-directed standing rules. Apply to every DAWBREAKER assignment, across sessions and builds. Read this file and applicable code/design guides before changing source. Explicit newer owner instructions take precedence.

## Definition of done
- Complete the entire requested scope to the fullest technically feasible capacity. Do not silently defer subtasks, deliver placeholders, or substitute plans for implementation.
- Fix root causes rather than masking symptoms. Refactor affected architecture where necessary; avoid unrelated rewrites.
- Use clear, consistent file and folder names, cohesive modules and a single source of truth. Consolidate duplicate implementations and remove obsolete code, references and dependencies after checking callers.
- Preserve approved UI, DSP, routing and behavior unless the owner requests changes. Continue new features alongside maintenance.
- All applicable project edits must support undo and redo, including compound edits.
- Review the full diff, dependencies, imports, types, API availability, concurrency, ownership, integration and regressions. Run available checks and add meaningful regression coverage. Aim for zero compile errors and actionable warnings; never claim that unrun checks passed.
- Push completed source work to main and verify the resulting commit and files. Never force-push or overwrite unrelated changes.
- Report exact changes, commit, verification evidence and any remaining blockers. Never label partial work complete. Prioritize execution over repetitive progress narration.

## Audio and performance
- Ultra-low CPU, GPU, memory and audio latency are core requirements.
- Real-time render callbacks must avoid allocation, locks, blocking, file I/O, logging and unsafe shared mutable state. Use bounded preallocated communication and explicit ownership; defer reclamation off the audio thread.
- Investigate clicks, pops, underruns and routing transitions at their root. Preserve DSP accuracy, calibrated meters and stable automation.
- Minimize redundant rendering, invalidations, polling and cache growth. Keep timeline and zoom geometry aligned. Measure performance rather than inventing results.
- Diagnostics belong in Settings, disabled by default, with no added continuous work when off. Provide exportable evidence; distinguish actual measurements from unavailable metrics.

## Design and delivery
- PRISM EQ uses the shared carousel/Add FX glass material only for the selected-band contextual HUD inside its analyzer graph. Other plug-in windows retain their existing front-panel controls and specialized editors; preserve DSP, parameter ranges, automation and undo behavior during this redesign.
- Preserve approved spatial frosted glass, neutral greys, saturated functional colors (no pastels), original LCD transport, toolbar chevrons, fader clip previews and calibrated dB markings. Consult approved references and existing design rules; do not redesign unrelated elements.
- Owner handles physical iPad testing, Codemagic and TestFlight when local Apple build tools are unavailable. Continue all feasible coding and static review rather than stopping solely for lack of Xcode.
- Do not promise compile success or runtime correctness without evidence. Clearly separate source implementation, static review, compilation and on-device validation.
- Keep engineering instructions current when the owner explicitly changes standing rules.

## Required design and code skills
The owner's design and code skills are installed in `.agents/skills/` (original upstream revisions and licenses in
`.agents/skills/SOURCES.md`; never edit them in place). They are mandatory: read and apply each one
that fits the task before writing or reviewing code, review the finished UI, animation or gesture work
against the same skills and fix what they flag, and name the skills applied in the commit body.

The ten required skills, by name and folder: Impeccable (`impeccable`), Apple Design (`apple-design`),
Animation Performance (`animation-performance`), Design Review (`ui-review`), Gestures (`gestures`),
Ask Emil (`ask-emil`), Break UI (`break-ui`), Choreograph (`choreograph`), Animate (`animate`) and
SwiftUI (`write-swift`, the publisher's Swift and SwiftUI skill). `emil-design-eng` ships with them and
is applied with every UI change.

To update a skill, copy the publisher's complete directory at a new revision, record the revision in
`SOURCES.md` and in `tools/skills/check.sh`, and run `tools/skills/check.sh` (it compares every file's
Git blob ID and mode with the publisher's tree and fails on any edited, missing or extra file).

| Task | Skills to apply |
|---|---|
| Any UI screen, panel, window, control or visual change | `impeccable`, `apple-design`, `emil-design-eng`, then `ui-review` (Design Review) on the result |
| Any animation or transition | `animate` (one element), `choreograph` (several together), `animation-performance` (frame budget) |
| Any touch, pointer, pencil or drag interaction | `gestures`, `apple-design` |
| Lists, names, counts and layouts that take user data | `break-ui` |
| Choosing which design or motion skill fits | `ask-emil` |
| Any Swift or SwiftUI source | `write-swift` |

The skills describe web examples in places; translate them to SwiftUI, Core Animation and UIKit and
keep the project rules above them: compositor-only motion, Reduce Motion honoured, no decorative
animation, no continuous background animation, nothing redrawn while hidden.
