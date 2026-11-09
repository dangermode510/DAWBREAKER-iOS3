#!/bin/sh
# File-private helpers used from another file (Linux, no Xcode). The tools/*/check.sh builds
# compile several app files into one module, where a `private extension` helper is visible to
# them all only because they share a file list; the iPad build compiles each file on its own
# terms and fails with "no exact matches" / "cannot find in scope". This lists any labelled
# subscript or method declared in a private / fileprivate extension (or marked private there)
# that another file calls, when no other file declares it without private.
# Usage: tools/privatescope/check.sh
here=$(cd "$(dirname "$0")" && pwd)
python3 - "$here/../../DAWBREAKER.swiftpm" <<'PY'
import os, re, sys
app = sys.argv[1]
files = {}
for d, _, names in os.walk(app):
    for n in names:
        if n.endswith(".swift"):
            p = os.path.join(d, n)
            files[os.path.relpath(p, app)] = open(p, errors="replace").read()

def blocks(text):
    """(is_private_extension, body) for every top-level extension."""
    for m in re.finditer(r"^((?:private|fileprivate) )?extension [^{\n]+\{", text, re.M):
        depth, i = 1, m.end()
        while i < len(text) and depth:
            depth += {"{": 1, "}": -1}.get(text[i], 0); i += 1
        yield bool(m.group(1)), text[m.end():i]

private, public = {}, set()
for rel, text in files.items():
    for priv, body in blocks(text):
        for m in re.finditer(r"^    ((?:private |fileprivate )?)(?:static |mutating )*(subscript\((\w+) |func (\w+)\()", body, re.M):
            key = ("sub", m.group(3)) if m.group(3) else ("func", m.group(4))
            if priv or m.group(1):
                private.setdefault(key, set()).add(rel)
            else:
                public.add(key)
    rest = text
    for priv, body in blocks(text):
        if priv:
            rest = rest.replace(body, "")
    for m in re.finditer(r"^\s*(?!private|fileprivate)(?:public |internal |static |mutating |@\w+ )*func (\w+)\(", rest, re.M):
        public.add(("func", m.group(1)))
    # Enum cases with payloads read like calls (.param(...)): not private helpers.
    for m in re.finditer(r"\bcase (\w+)\(", text):
        public.add(("func", m.group(1)))
    for m in re.finditer(r"^\s*(?!private|fileprivate)(?:public |internal |static )*subscript\((\w+) ", rest, re.M):
        public.add(("sub", m.group(1)))

bad = []
for key, homes in sorted(private.items()):
    if key in public:
        continue
    kind, name = key
    use = re.compile(r"\[" + name + r":" if kind == "sub" else r"\." + name + r"\(")
    for rel, text in files.items():
        if rel not in homes and use.search(text):
            bad.append(f"{rel} uses {'subscript(' + name + ':)' if kind == 'sub' else name + '()'} that is private to {', '.join(sorted(homes))}")
for b in bad:
    print("PRIVATE", b)
print(f"privatescope: {'FAILED' if bad else 'ok'} ({len(private)} private extension members checked)")
sys.exit(1 if bad else 0)
PY
