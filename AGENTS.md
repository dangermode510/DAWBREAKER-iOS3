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
- Preserve approved spatial frosted glass, neutral greys, saturated functional colors (no pastels), original LCD transport, toolbar chevrons, fader clip previews and calibrated dB markings. Consult approved references and existing design rules; do not redesign unrelated elements.
- Owner handles physical iPad testing, Codemagic and TestFlight when local Apple build tools are unavailable. Continue all feasible coding and static review rather than stopping solely for lack of Xcode.
- Do not promise compile success or runtime correctness without evidence. Clearly separate source implementation, static review, compilation and on-device validation.
- Keep engineering instructions current when the owner explicitly changes standing rules.
