#!/usr/bin/env python3
"""Brings the drum machine app's kits, sounds and patterns over from its repo (tabdanger/BreakBoss) at one
commit into the Step Sequencer (Resources/DrumKits, through build_kits.py) and records which commit that was.

  1. tools/drumkits/build_kits.py makes DrumKits.json, DrumPatterns.json and Samples/ from that commit,
     with DAWBREAKER's own one-shot kits and sounds (own_kits.json) kept, and the pattern styles in
     dropped_styles.txt left out.
  2. tools/drumkits/breakboss_sync.json: the commit, its date and the kit / pattern / sound counts
     (tools/drumkits/check.py reads the counts from it).

Only data comes over: DAWBREAKER has none of that app's code (its Step Sequencer is its own).

Usage (from the DAWBREAKER repo root; the clone needs the commit fetched):
  tools/drumkits/sync_breakboss.py path/to/BreakBoss [commit]      (commit defaults to origin/main)
Running it twice at the same commit changes nothing.
"""
import json, os, subprocess, sys

args = [a for a in sys.argv[1:] if not a.startswith("--")]
if not args:
    sys.exit(__doc__)
repo = os.path.abspath(args[0])
here = os.path.dirname(os.path.abspath(__file__))
drumkits = os.path.join(os.path.dirname(os.path.dirname(here)), "DAWBREAKER.swiftpm", "Resources", "DrumKits")
STAMP = os.path.join(here, "breakboss_sync.json")

def git(*a):
    return subprocess.run(["git", "-C", repo, *a], capture_output=True, check=True, text=True).stdout

commit = git("rev-parse", "--verify", "--end-of-options", (args[1] if len(args) > 1 else "origin/main") + "^{commit}").strip()
date = git("show", "-s", "--format=%cI", commit).strip()

subprocess.run([sys.executable, "-B", os.path.join(here, "build_kits.py"), repo, commit], check=True)

kits = json.load(open(os.path.join(drumkits, "DrumKits.json")))
patterns = json.load(open(os.path.join(drumkits, "DrumPatterns.json")))["patterns"]
own = json.load(open(os.path.join(here, "own_kits.json")))
stamp = {"repo": "tabdanger/BreakBoss", "commit": commit, "date": date,
         "sequencer": {"kits": len(kits["kits"]), "patterns": len(patterns),
                       "sounds": len(os.listdir(os.path.join(drumkits, "Samples")))},
         "own": {"kits": len(own["kits"]), "sounds": len(own["sounds"])}}
text = json.dumps(stamp, indent=2) + "\n"
if not os.path.exists(STAMP) or open(STAMP).read() != text:
    open(STAMP, "w").write(text)
s = stamp["sequencer"]
print(f"BreakBoss {commit[:7]} ({date}): {s['kits']} kits ({stamp['own']['kits']} DAWBREAKER's own), "
      f"{s['patterns']} patterns, {s['sounds']} sound files")
