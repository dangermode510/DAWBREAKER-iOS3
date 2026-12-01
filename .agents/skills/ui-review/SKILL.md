---
name: "ui-review"
description: "Use to critique a screen, flow, prototype or running build, accessibility included, and rank what is broken, such as check this page before I ship, is it accessible, it feels janky."
---

<!-- From the design.how skills (arla6ka/design.how). The criteria reference is inlined at the end. -->

# UI review

The render is the evidence. A description, DOM text or source code only supports it. Severity, the 13 criteria and the edge cases are in Review criteria below. An installed design system's own rules come first and count as agreed criteria.

## Steps

1. **Scope.** What the caller names, else the branch's changed screens, else the five top routes.
2. **Lint.** Run the project's own lint on the scoped files. Record the command and exit code.
3. **Capture** each screen at each width (the app's narrowest and widest, 390 and 1280 by default) in the states that matter, one fresh navigation per width. Use the host's browser tool and save the accessibility tree yourself, writing only under `.ui-review/`. Do not trigger the app's writes to shared data. Run the project's accessibility scanner too when it has one.
4. **Fix the purpose** of each screen in one line. Mark it assumed when the caller did not give it.
5. **Probe the traps** each screen has, on a local build only: keyboard path, focus after close, loading and error states, a throttled tab, reduced motion, and a touch width. Each probe gets a measured result or a reason it did not run. Measure press feedback with the Event Timing API (a `PerformanceObserver` on `event` entries, each `duration` under 100 ms). Do not click anything that writes to shared data.
6. **Walk the criteria** at each width. Cite each finding by number and name, or by the installed rule's ID.
7. **Sort.** With more than one reviewer available (a panel), give each the same prompt and no persona, read only. The coordinator then sorts every finding into `blocking`, `should-fix`, `note` or `dismissed`, naming who raised it and giving one line of reason. A finding raised by two reviewers on their own is the strongest signal. Dismiss nitpicks, hypotheticals nobody traced to a real call site, and "I would have done it differently". Within a bucket, put surfaces that write data first, then order by places hit. Without a panel, do the same alone.
8. **Walk the edge cases** and mark each shown or not shown.
9. **Write the verdict last.**

## Rules

- A finding has a criterion, a findable location (the element by role and name, with its capture, as in `button 'Save changes' (settings-1280.png)`), the width, and the evidence. A finding that rests on taste is dropped to Left out.
- Wrong: "The spacing feels tight." Right: "Label sits 24 px from its own field and 8 px from the next one (criterion 4, settings-390.png)."
- An inferred finding is written as the check that settles it. An inferred `blocking` finding makes the verdict `no, pending <the check>`.
- A claim that something works or is fixed names a command or capture from this session.
- Contrast, target size and keyboard problems are ranked. A change to the accessibility tree that only adds semantics is ranked. One that removes or restructures semantics goes to a person.
- A finding or pass on responsiveness to input (criterion 13) from a screenshot is invalid. It needs a measured probe. A focus ring is the reverse. Reach the control with real Tab presses and judge the ring from the capture, because a container that draws it through `:has(:focus-visible)` leaves the focused element reporting no outline.
- Product decisions behind a fix go to For a person to decide. Keeping the user's input is never one.

## Output

The first line answers the ask in plain words. The ship line follows: `Ready to ship: no. Enter in Email cancels the invite (blocking 1, should-fix 2, 3 questions for a person).` Any `blocking` finding makes the verdict `no`, an inferred one `no, pending <the check>`, `should-fix` alone `yes, with fixes`, only notes `yes`.

Then, in order:

1. **Review record.** Source, tool, widths, date, criteria, the purpose marked given or assumed, every assumption and gap.
2. **Findings** by bucket, each with who raised it, what was seen, where, criterion, why it matters here, evidence, and the fix as a check that fails on the current build (`Fix Enter in Email so that it sends 1 POST`).
3. **Edge cases not shown.** One line each.
4. **For a person to decide.**
5. **Dismissed and left out.** Each with who raised it and the reason.

Run on its own, save the report to `.ui-review/<date>-<flow>.md` with captures beside it. When a coordinator asks for captures only, return the capture paths, widths and `Coverage:` line, and no findings. The chat reply gives the answer and ship lines, each command with its exit code, and one prompt the person can paste to take the next step.

## Done

Every finding has a criterion, a location, evidence and only the widths where it shows. Every probe has a result or a reason. The first line, the ship line and the summary agree. The last line reads `Coverage:` with the routes, widths, themes and probes measured, then what was not.

# Review criteria

A starting set. Replace it with the criteria your team agreed on, because an unagreed criterion becomes a finding someone has to defend.

## Severity

**blocking.** The user cannot finish the task, or is likely to lose data, spend money or take an irreversible action without meaning to. A user who believes the task finished when it did not cannot finish.

**should-fix.** The user gets there but loses time to confusion or detours, or may end up with an outcome they did not want.

**note.** A small inconsistency, or a pattern worth settling before other screens copy it.

When a finding could go either way, choose the milder level and say why in one sentence. The exception is shown versus sent. When a field shows one value while the request sends another, and the hidden value grants access, spends money or picks a recipient, it is `blocking`. Otherwise `should-fix`.

## Sorting

- Merge repeats into one finding with a count. When one finding's recovery lands in another, rank them together.
- Flag `system-caused` when the root is a token, preset or component (every menu opening on a slow preset). It merges every screen it hits, and its fix goes to the system.
- Taste goes to Left out. A deliberate departure, or a problem no criterion covers, goes to For a person to decide.

## Criteria

1. **The purpose is clear on arrival.** Title, main heading and primary action name the same task.
2. **One action leads.** The likeliest next step has the most visual weight, and no two actions compete for first.
3. **Visual order follows importance.** Blur the capture and name the one element that still reads first. None is a finding.
4. **Related things sit together.** A label sits closer to its own field than to the next one.
5. **Labels name the result.** A button says what happens when it is used. Nothing needs a tooltip or a guess.
6. **The user knows where they are.** The step, list item or section is visible, and so is the way back.
7. **The screen shows what is happening.** Loading, saving, success and failure look different, and feedback sits at its trigger. A copy shows a brief inline check on its button, not a notification. A form error marks the field itself. An optimistic update that fails puts the change back and says so where it happened.
8. **Mistakes are hard to make and easy to fix.** Irreversible actions ask for confirmation. Reversible ones offer undo, and a confirm on a reversible action is a note. Errors say what went wrong and how to fix it, next to the cause, and keep what was entered. A field shows the value that will be sent.
9. **The task asks for no more than it needs.** A value the app already knows is prefilled.
10. **It matches the rest of the product.** Patterns that look the same behave the same. A departure has a reason in code, a spec or a comment, or it is a finding. Optical misalignment and oversized icons are findings here.
11. **Content holds up at the extremes.** The longest realistic names, large numbers, translated text, missing values, very short content. Text the user chose to identify something, such as a name, wraps and never truncates (`trap/chosen-text-truncated`).
12. **It works at every reviewed width.** Nothing essential is cut off or hidden without a way to reach it. Controls stay reachable at 390 and at the widths where the layout switches.
13. **It answers the hand.** Every press shows feedback within 100 ms. Input motion tracks the pointer. Nothing waits on an animation before taking the next input. Focus and selection land where the hand expects. Evidence is measured, never a screenshot. Cite the trap, such as `trap/press-delayed` or `trap/motion-blocks-input`.

## Edge cases

Mark each shown or not shown. A case not shown is a question for the designer, not a mistake.

Empty. Loading, and slow loading. Error, including a failed save. Partial data. Long and very short content. Narrowest and widest width, and one where the layout switches. First use and a returning user with lots of data. No permission, or a read-only role. Offline. Success after the main action. An empty state that says what goes here and offers the first action. Stand-in content that is the kind of thing it stands for, at a realistic length. On touch: no hover that flashes or sticks, no input zoom on focus, no keyboard before the user asked. Motion: reduced motion on, the same action repeated quickly, a throttled CPU.

## What not to report

- Preferences no criterion supports.
- Token use, component choice or a spec's completeness. The project's own design-system check covers them. An installed system's rule is the exception because it is an agreed criterion.
- Rewritten copy. Flag the unclear text and say what is unclear.
- Code defects such as console errors. Mention once under For a person to decide so they reach QA.
- Motion that uses a named preset correctly and still looks wrong. Hand it over with a slow-playback capture.