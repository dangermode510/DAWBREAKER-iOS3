# CLAUDE.md

Standing instructions for Claude sessions working on DAWBREAKER, Danger Audio's iPad DAW
(Swift and SwiftUI, opened as `DAWBREAKER.swiftpm`). Read `DAWBREAKER.swiftpm/CODE_GUIDE.md`
first: it maps every file to its job and holds the rules that keep the app fast and honest.

## Where things are

| Path | What it is |
|---|---|
| `DAWBREAKER.swiftpm/` | The app: `Catalog/` (parameter map, effect catalog), `Model/` (project, undo, session), `Engine/` (realtime audio), `Editors/`, `UI/`, `Stock/` (built-in plug-ins and Danger Audio's own apps), `Tests/` (launch self-tests) |
| `DAWBREAKER.swiftpm/Native/`, `docs/ARCHITECTURE_MIGRATION.md` | The native C++ audio core (bit-identical to the Swift it replaces, `tools/native/check.sh`) and the Swift + C++ + Metal migration log |
| `DAWBREAKER.swiftpm/CODE_GUIDE.md` | Read this first: the file map and the rules |
| `docs/STATUS.md` | The changelog and the honest state of the project (newest `## ` entry at the top) |
| `docs/FEATURES.md` | Every feature, its state (TestFlight / Next build / Removed / Open) and commit |
| `docs/DESIGN_RULES.md`, `docs/SIGNAL_PATH.md` | Design rules; tap points, dry/wet laws, threads |
| `Design/Reference/` | The approved mock-ups; the layout is locked to them |
| `tools/<area>/check.sh` | One Linux check per area (compiles the sources it covers with `swiftc`, no Xcode) |
| `codemagic.yaml`, `codemagic/` | The iPad build: compile check, TestFlight upload (run by hand), store status |

## Workflow

- Push straight to `main`. No pull requests, no side branches left behind.
- Build every feature in full. No stubs, no placeholders passed off as working.
- Every app change gets a `docs/STATUS.md` entry and a `docs/FEATURES.md` line in the same push.
- `docs/STATUS.md` entries become the app's What's New and TestFlight's What to Test: plain feature
  notes, titled `## What changed (date)`. Neutral wording; never quote, paraphrase or name the
  person who asked for a change. The same goes for docs and code comments.
- Never upload to TestFlight or the App Store without the owner's explicit approval.
- Always load and apply the design and code skills installed in `.agents/skills/` on all DAWBREAKER
  work (see `AGENTS.md`, "Required design and code skills"): impeccable, ui-review, apple-design,
  emil-design-eng, gestures, animation-performance, break-ui, ask-emil, animate, choreograph and
  write-swift. `tools/skills/check.sh` verifies they are the publishers' originals.

## Checks before every push

- Run only the checks that cover the changed files: find them with
  `grep -l '<ChangedFile>.swift' tools/*/check.sh`. Never the whole suite for a small change.
- Run `tools/uicalls/check.sh` before every push (a few seconds). It reads every source file, the SwiftUI
  and UIKit ones no Linux check compiles, for two iPad-only errors: an argument a struct's memberwise
  init doesn't take, and a property declared twice in one type.
- Skip the knob audit (`tools/knobtaper/check.sh`, about 45 minutes) unless knobs or tapers changed.
- The build box has 4 cores: at most 2 checks in parallel. Re-run a timing-limited check on its own
  before calling it a failure.
- Run `tools/cpu/check.sh` when DSP changes, and `tools/names/check.sh` always.
- Do a refactoring pass over the code you touched.
- Linux checks do not catch iPad compile errors; only the iPad build in `codemagic.yaml` does.
  Watch for non-exhaustive `switch` statements and strict Swift type mixing.

## Hard rules

- **CPU:** nothing over 2 % of one core; an instrument aims for about 0.25 %. No quality drop under
  heat. 100 tracks with plug-ins stay under 10 %.
- **No other companies' or products' names anywhere** in the repo: code, comments, UI text, presets,
  kits, sample names, docs, tools, commits, the site. Describe the behaviour or the sound instead,
  never credit another product for a sound. `tools/names/check.sh` must pass; add any new name to
  `tools/names/forbidden.txt`. Danger Audio and its own apps are fine (DAWBREAKER, MS26, Red Clip,
  Console E, 500 RACK, BreaKing, J37 Tape, CPTP, DEFUSE).
- **Realtime calls:** `os_workgroup` and `fenv` are reached only through `dlsym` in
  `Engine/RealtimeCalls.swift`.
- **The audio thread never waits:** no locks it must wait on, no allocation, no printing, no reading
  `@Published` values (CODE_GUIDE rule 1).
- **Landscape only:** the app turns only between the two landscape orientations.
- **MS26 is the default instrument** on every new instrument track; never an empty slot.
- **Never restyle the 500-series faces.** New stock plug-ins get a Spatial face with their own accent.
- **Colours** come from palette roles, never literal greys (see CODE_GUIDE, "Before you change anything").
- `Stock/<Name>/` folders were imported once with `tools/port_app.py` and are now edited in place.
