#!/usr/bin/env python3
"""Fails when any other company's or product's name (forbidden.txt) appears in the repository.

Every tracked text file is read. Skipped: licence texts (their copyright notices must stay),
lines holding "Copyright" (licence attributions the licences require), lines marked
"names-check:" (a saved id older songs still load by, never shown), and the stock-sound
old-file-name lookup table (keys only, never shown).

Also skipped, by the owner's decision of 2026-12-01 to keep video-link import in Q-Sampler only:
the vendored video library (DAWBREAKER.swiftpm/Vendor/, third-party source kept as published) and
the two files that call it or match its link hosts (Engine/SampleVideoSource.swift,
Engine/SampleLink.swift), and the two Linux checks that test them against the real link hosts
(tools/inputsecurity, tools/legacy-stream-fixtures). Nothing the user reads names the site: the menu, field and error texts
say "video".

Also skipped, by the owner's decision of 2026-12-21: the Spaces headphone measurement list
(Resources/SpacesProfiles.json), whose model names are how a listener finds their headphones.
Usage: tools/names/check.sh
"""
import os, re, subprocess, sys

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.abspath(os.path.join(here, "..", ".."))
SKIP_FILES = re.compile(r"(LICENSE[^/]*$|/sample_names\.json$|^tools/names/"
                        r"|^\.agents/skills/"  # Attributed third-party development resources, outside the product.
                        r"|^DAWBREAKER\.swiftpm/Vendor/"
                        r"|^DAWBREAKER\.swiftpm/Engine/(SampleVideoSource|SampleLink)\.swift$"
                        r"|^tools/(inputsecurity|legacy-stream-fixtures)/"  # tests of the two files above and the vendored library
                        r"|^DAWBREAKER\.swiftpm/Resources/SpacesProfiles\.json$)")
SKIP_LINE = re.compile(r"Copyright|names-check:")

def patterns():
    out = []
    for raw in open(os.path.join(here, "forbidden.txt"), encoding="utf-8"):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        flags = re.IGNORECASE
        if line.startswith("case:"):
            line, flags = line[5:], 0
        out.append((line, re.compile(r"(?<![A-Za-z0-9])(?:" + line + r")(?![A-Za-z0-9])", flags)))
    return out

def main():
    pats = patterns()
    files = subprocess.run(["git", "ls-files"], cwd=root, capture_output=True, text=True).stdout.split("\n")
    hits = 0
    for rel in files:
        if not rel or SKIP_FILES.search(rel):
            continue
        try:
            text = open(os.path.join(root, rel), encoding="utf-8").read()
        except (UnicodeDecodeError, IsADirectoryError, FileNotFoundError):
            continue  # images, audio, model weights
        if "\0" in text:
            continue
        for n, line in enumerate(text.split("\n"), 1):
            if SKIP_LINE.search(line):
                continue
            for word, rx in pats:
                m = rx.search(line)
                if m:
                    hits += 1
                    if hits <= 200:
                        print(f"  {rel}:{n}: {m.group(0)!r}  {line.strip()[:140]}")
                    break
    if hits:
        print(f"names: FAILED, {hits} line(s) name another company or product")
        sys.exit(1)
    print(f"names: {len(files) - 1} files, {len(pats)} names, none found")

main()
