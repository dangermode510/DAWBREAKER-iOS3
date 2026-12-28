"""Compile errors as pass / fail steps, so they can be read without a Codemagic login.

Codemagic's GitHub check run lists every step of a build with a tick or a cross, but none of a
step's output. The "DAWBREAKER error map" workflow therefore turns the first few compiler errors
into bits: for error k, the file (its 1-based place in the sorted list of the package's Swift
files, 0 = no error) and the line, each written as binary, one step per bit, a step failing for a
1. `decode` reads a check run's step list back into "file:line" (see tools/codemagic/errors.sh).

  python3 codemagic/scripts/error_map.py encode <xcodebuild log> <out dir>
  python3 codemagic/scripts/error_map.py bit <out dir> <name>       exit status = that bit
  python3 codemagic/scripts/error_map.py steps                      the workflow's step YAML
  python3 codemagic/scripts/error_map.py decode <check run text file>
"""
import os
import re
import subprocess
import sys

ERRORS = 3          # errors reported
FILE_BITS = 10      # up to 1,023 Swift files
LINE_BITS = 13      # up to line 8,191
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PAT = re.compile(r"^(/[^:\n]+\.swift):(\d+):(\d+): error: (.+)$", re.M)


def swift_files():
    """The package's Swift files, relative to DAWBREAKER.swiftpm, sorted (the same on any machine)."""
    # ERROR_MAP_REV: decode against the commit that was built (its file list), not the checkout.
    rev = os.environ.get("ERROR_MAP_REV")
    if rev and not re.fullmatch(r"[0-9a-fA-F]{7,64}", rev):
        raise ValueError("ERROR_MAP_REV must be a commit hash")
    cmd = ["git", "ls-tree", "-r", "--name-only", rev, "DAWBREAKER.swiftpm"] if rev else ["git", "ls-files", "DAWBREAKER.swiftpm"]
    out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True).stdout
    return sorted(p[len("DAWBREAKER.swiftpm/"):] for p in out.splitlines() if p.endswith(".swift"))


def relative(path):
    """A path in the log (the package itself, or its copy under xcode/build/app/Sources)."""
    for marker in ("/xcode/build/app/Sources/", "/DAWBREAKER.swiftpm/"):
        if marker in path:
            return path.split(marker, 1)[1]
    return path


def names():
    for k in range(1, ERRORS + 1):
        for b in range(FILE_BITS):
            yield f"e{k}_file_{b}", f"Error {k} file bit {b}"
        for b in range(LINE_BITS):
            yield f"e{k}_line_{b}", f"Error {k} line bit {b}"


def encode(log_path, out_dir):
    text = open(log_path, errors="replace").read() if os.path.exists(log_path) else ""
    files = swift_files()
    found, seen = [], set()
    for path, line, _col, msg in PAT.findall(text):
        rel = relative(path)
        if (rel, line) in seen:
            continue
        seen.add((rel, line))
        found.append((rel, int(line), msg))
    os.makedirs(out_dir, exist_ok=True)
    bits = {}
    for k in range(1, ERRORS + 1):
        rel, line, _ = found[k - 1] if k <= len(found) else ("", 0, "")
        index = files.index(rel) + 1 if rel in files else (2 ** FILE_BITS - 1 if rel else 0)
        for b in range(FILE_BITS):
            bits[f"e{k}_file_{b}"] = (index >> b) & 1
        for b in range(LINE_BITS):
            bits[f"e{k}_line_{b}"] = (min(line, 2 ** LINE_BITS - 1) >> b) & 1
    for name, bit in bits.items():
        with open(os.path.join(out_dir, name), "w") as f:
            f.write(str(bit))
    print(f"{len(found)} compile errors in Swift files.")
    for rel, line, msg in found[:40]:
        print(f"  {rel}:{line}: {msg}")


def bit(out_dir, name):
    if name not in {key for key, _ in names()}:
        sys.exit("Unknown error map bit")
    path = os.path.join(out_dir, name)
    sys.exit(1 if os.path.exists(path) and open(path).read().strip() == "1" else 0)


def steps():
    for name, title in names():
        print(f"      - name: {title}")
        print(f"        script: python3 codemagic/scripts/error_map.py bit \"$HOME/error-map\" {name}")
        print("        ignore_failure: true")


def decode(text_path):
    text = open(text_path).read()
    files = swift_files()
    marks = {}
    for line in text.splitlines():
        m = re.search(r"(:white_check_mark:|:x:|:warning:|✅|❌|⚠️).*?Error (\d+) (file|line) bit (\d+)", line)
        if m:
            marks[(int(m.group(2)), m.group(3), int(m.group(4)))] = 0 if m.group(1) in (":white_check_mark:", "✅") else 1
    if not marks:
        print("No error map in this check run (not the error map workflow, or the build never got that far).")
        return
    for k in range(1, ERRORS + 1):
        index = sum(marks.get((k, "file", b), 0) << b for b in range(FILE_BITS))
        line = sum(marks.get((k, "line", b), 0) << b for b in range(LINE_BITS))
        if index == 0:
            if k == 1:
                print("No compile errors in Swift files.")
            break
        name = files[index - 1] if index - 1 < len(files) else "(a file outside the package)"
        print(f"error {k}: DAWBREAKER.swiftpm/{name}:{line}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "encode":
        encode(sys.argv[2], sys.argv[3])
    elif cmd == "bit":
        bit(sys.argv[2], sys.argv[3])
    elif cmd == "steps":
        steps()
    elif cmd == "decode":
        decode(sys.argv[2])
    else:
        print(__doc__)
        sys.exit(2)
