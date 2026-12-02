#!/usr/bin/env python3
"""iPad-only compile errors the Linux checks can't see (they never compile the SwiftUI / UIKit
files). A source-level pass over every .swift file in the app for error classes that broke
iPad builds:

1. Extra argument in a memberwise init: a call `Name(label: …)` to a struct with no init of its
   own, where `label` is not one of its stored properties ("extra argument 'snap' in call").
2. Two stored or computed properties with the same name in one type, its extensions included
   ("invalid redeclaration of 'shown'").
3. Arguments out of order for an explicit initializer, when the supplied labels match a
   known signature but their order matches none of its overloads.

It reads the code only (comments and string literals stripped); it does not type-check. Types
whose name appears more than once (nested types in two places) are skipped, as are `#if` blocks'
alternatives, so a hit is a real error.

Usage: tools/uicalls/check.sh [--self-test]
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "DAWBREAKER.swiftpm")

IDENT = r"[A-Za-z_][A-Za-z0-9_]*"


def strip(src):
    """Comments and string literals become spaces (newlines kept, so line numbers hold)."""
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i)); i = j
        elif src.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if src.startswith("/*", j): depth += 1; j += 2
                elif src.startswith("*/", j): depth -= 1; j += 2
                else: j += 1
            out.append(re.sub(r"[^\n]", " ", src[i:j])); i = j
        elif src.startswith('"""', i) or c == '"' or (c == "#" and re.match(r'#+"', src[i:])):
            hashes = len(re.match(r"#*", src[i:]).group(0))
            k = i + hashes
            triple = src.startswith('"""', k)
            close = ('"""' if triple else '"') + "#" * hashes
            j = k + (3 if triple else 1)
            depth = 0
            while j < n:
                if src[j] == "\\" and not hashes:
                    if src.startswith("\\(", j): depth += 1; j += 2; continue
                    j += 2; continue
                if depth:
                    if src[j] == "(": depth += 1
                    elif src[j] == ")": depth -= 1
                    j += 1; continue
                if src.startswith(close, j): j += len(close); break
                if src[j] == "\n" and not triple: break
                j += 1
            out.append('""' + re.sub(r"[^\n]", " ", src[i:j])[2:]); i = j
        else:
            out.append(c); i += 1
    return "".join(out)


def drop_if_alternatives(code):
    """Keeps only the first branch of each #if … #elseif / #else … #endif (blanked, not removed)."""
    lines = code.split("\n")
    stack = []  # per #if: True while inside a later branch
    for k, line in enumerate(lines):
        s = line.strip()
        if s.startswith("#if"):
            stack.append(False)
        elif s.startswith("#elseif") or s.startswith("#else"):
            if stack: stack[-1] = True
        elif s.startswith("#endif"):
            if stack: stack.pop()
        elif any(stack):
            lines[k] = " " * len(line)
    return "\n".join(lines)


def match_brace(code, i):
    """code[i] == '{': index of its closing '}'."""
    depth = 0
    for j in range(i, len(code)):
        if code[j] == "{": depth += 1
        elif code[j] == "}":
            depth -= 1
            if depth == 0: return j
    return len(code) - 1


TYPE_RE = re.compile(r"\b(struct|class|enum|actor|extension|protocol)\s+(" + IDENT + r"(?:\." + IDENT + r")*)[^{;]*?\{")
PROP_RE = re.compile(r"^\s*((?:@" + IDENT + r"(?:\([^)]*\))?\s+)*)((?:(?:private|fileprivate|internal|public|open)(?:\(set\))?\s+|static\s+|class\s+|lazy\s+|weak\s+|unowned\s+|nonisolated\s+|override\s+|final\s+|dynamic\s+)*)(let|var)\s+(" + IDENT + r")\b(.*)$")


def top_level_lines(code, start, end):
    """(offset, line) of each line of code[start:end] at the body's own depth (not nested)."""
    depth, line_start, start_depth, out = 0, start, 0, []
    for j in range(start, end):
        c = code[j]
        if c == "\n" or c == ";":
            if start_depth == 0: out.append((line_start, code[line_start:j]))
            line_start, start_depth = j + 1, depth
        elif c in "{(": depth += 1
        elif c in "})": depth -= 1
    if start_depth == 0 and code[line_start:end].strip(): out.append((line_start, code[line_start:end]))
    return out


def split_top(text):
    """Splits at commas outside brackets, up to a `{`."""
    depth, parts, start = 0, [], 0
    for j, c in enumerate(text):
        if c in "([<": depth += 1
        elif c in ")]>": depth -= 1
        elif c == "{" and depth == 0: text = text[:j]; break
        elif c == "," and depth == 0: parts.append(text[start:j]); start = j + 1
    parts.append(text[start:])
    return parts


def init_labels(code, i):
    """code[i] == '(' of an init's parameter list: its external labels (None for `_`)."""
    out = []
    for a in (args_of_raw(code, i) or []):
        m = re.match(r"^\s*(" + IDENT + r")(?:\s+" + IDENT + r")?\s*:", a)
        if m: out.append(None if m.group(1) == "_" else m.group(1))
    return out


def enclosing(code, path, pos):
    """The braces a declaration at `pos` sits in: (file, open, close), or None at file scope."""
    depth = 0
    for j in range(pos - 1, -1, -1):
        c = code[j]
        if c == "}": depth += 1
        elif c == "{":
            if depth == 0: return (path, j, match_brace(code, j))
            depth -= 1
    return None


def groups(types):
    """Each type with its extensions: [(name, primary or None, [entries])]. A nested type is its own
    group (its scope tells it apart); extensions join the file-scope type of their name."""
    out = []
    for name, entries in types.items():
        prims = [e for e in entries if e["kind"] != "extension"]
        exts = [e for e in entries if e["kind"] == "extension"]
        top = [e for e in prims if e["scope"] is None]
        for e in prims:
            if e["scope"] is not None: out.append((name, e, [e]))
        if len(top) == 1: out.append((name, top[0], top + exts))
    return out


def scan(files):
    """types: name -> list of {kind, file, line, props: [(name, line, stored, has_default, static)], init}"""
    types = {}
    for path, code in files:
        for m in TYPE_RE.finditer(code):
            kind, name = m.group(1), m.group(2).split(".")[-1]
            if kind == "protocol": continue
            open_i = m.end() - 1
            close_i = match_brace(code, open_i)
            entry = {"kind": kind, "file": path, "line": code.count("\n", 0, m.start()) + 1,
                     "props": [], "init": False, "scope": enclosing(code, path, m.start())}
            for off, line in top_level_lines(code, open_i + 1, close_i):
                if re.match(r"^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|public|internal|convenience|required|override|nonisolated)\s+)*init\s*[?!]?\s*[(<]", line):
                    entry["init"] = True
                    k = off + line.index("init")
                    k = code.index("(", k)
                    entry.setdefault("inits", []).append(init_labels(code, k))
                pm = PROP_RE.match(line)
                if not pm: continue
                mods, kw, pname, rest = pm.group(2), pm.group(3), pm.group(4), pm.group(5)
                static = "static" in mods or re.search(r"\bclass\s", mods) is not None
                # `var a = 0, b = 1` and `let (a, b)` are left alone.
                stored = not re.match(r"^\s*(?::[^={]*)?\{", rest)
                if re.match(r"^\s*:[^={]*\{\s*$", rest) or re.match(r"^\s*:[^=]*\{\s*(get|set|willSet|didSet)\b", rest):
                    stored = rest.find("didSet") >= 0 or rest.find("willSet") >= 0
                has_default = "=" in rest.split("{")[0] or kw == "var" and re.search(r":\s*[^=]*\?\s*(\{|$)", rest) is not None
                wrapped = bool(pm.group(1).strip())
                line_no = code.count("\n", 0, off) + 1
                entry["props"].append((pname, line_no, stored, has_default or wrapped, static, kw, wrapped))
                # `let a, b: Double` / `var a: Float = 0, b: Float = 1`: every name is a property.
                if stored:
                    for seg in split_top(rest)[1:]:
                        sm = re.match(r"^\s*(" + IDENT + r")\s*([:=]|$)", seg)
                        if sm:
                            entry["props"].append((sm.group(1), line_no, True, "=" in seg or wrapped, static, kw, wrapped))
            types.setdefault(name, []).append(entry)
    return types


def duplicate_properties(types):
    errors = []
    for name, _primary, entries in groups(types):
        seen = {}
        for e in entries:
            for (p, line, _stored, _d, static, _kw, _w) in e["props"]:
                key = (p, static)
                if key in seen and seen[key] != (e["file"], line):
                    f0, l0 = seen[key]
                    errors.append(f"{rel(e['file'])}:{line}: invalid redeclaration of '{p}' in {name} (first at {rel(f0)}:{l0})")
                else:
                    seen.setdefault(key, (e["file"], line))
    return errors


def args_of(code, i):
    """code[i] == '(': the top-level argument labels of the call (None for an unlabelled one)."""
    out = []
    for a in args_of_raw(code, i):
        m = re.match(r"^\s*(" + IDENT + r")\s*:(?!:)", a)
        if m: out.append(m.group(1))
        elif a.strip(): out.append(None)
    return out


def args_of_raw(code, i):
    """code[i] == '(': the text of each top-level argument."""
    depth, j, labels, arg_start = 0, i, [], i + 1
    n = len(code)
    while j < n:
        c = code[j]
        if c in "([{": depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                labels.append(code[arg_start:j]); break
        elif c == "," and depth == 1:
            labels.append(code[arg_start:j]); arg_start = j + 1
        j += 1
    return labels


def arguments_in_order(labels, signature):
    """Supplied arguments keep declaration order; defaulted parameters may be omitted."""
    remaining = iter(signature)
    return all(any(candidate == label for candidate in remaining) for label in labels)


def initializer_arguments(types, files):
    """A call resolves to the innermost struct of that name whose scope holds it, else the one
    file-scope struct of that name; a name with neither (a system type such as Color, only
    shadowed inside some other type) is left alone."""
    aliases = set()
    for path, code in files:                      # `typealias N = Other`: N is not a struct here
        aliases.update(re.findall(r"\btypealias\s+(" + IDENT + r")\b", code))
    structs = {}                                  # name -> scoped constructor signatures
    for name, primary, entries in groups(types):
        if name in aliases: continue
        allowed = None
        if primary["kind"] == "struct" and not primary["init"]:
            stored = [x for x in primary["props"] if x[2] and not x[4]]
            allowed = {x[0] for x in stored if not (x[5] == "let" and x[3] and not x[6])}
        others = [set(l for l in labels if l) for e in entries if e["kind"] == "extension" for labels in e.get("inits", [])]
        signatures = [labels for e in entries for labels in e.get("inits", [])]
        structs.setdefault(name, []).append((primary["scope"], allowed, primary["kind"], others, signatures))
    errors = []
    call = re.compile(r"(?<![\w.])(" + IDENT + r")\s*\(")
    for path, code in files:
        for m in call.finditer(code):
            name = m.group(1)
            if name not in structs: continue
            pos = m.start()
            inner = [x for x in structs[name] if x[0] is not None and x[0][0] == path and x[0][1] < pos < x[0][2]]
            if inner:
                target = max(inner, key=lambda x: x[0][1])
            else:
                top = [x for x in structs[name] if x[0] is None]
                if len(top) != 1: continue
                target = top[0]
            scope, allowed, kind, others, signatures = target
            if kind != "struct": continue
            before = code[max(0, pos - 12):pos]
            if re.search(r"\b(struct|class|enum|func|case|extension)\s*$", before): continue
            labels = args_of(code, m.end() - 1)
            if labels is None: continue
            if allowed is None:
                # Unknown labels may belong to an initializer this source pass cannot parse.
                # Only diagnose order when every supplied label fits a known signature.
                compatible = [s for s in signatures if all(labels.count(l) <= s.count(l) for l in set(labels))]
                if compatible and not any(arguments_in_order(labels, s) for s in compatible):
                    line = code.count("\n", 0, pos) + 1
                    errors.append(f"{rel(path)}:{line}: arguments out of order in call to {name}(…)")
                continue
            used = set(l for l in labels if l)
            if any(used <= o for o in others if used): continue   # an extension's own init
            for lab in labels:
                if lab is not None and lab not in allowed:
                    line = code.count("\n", 0, pos) + 1
                    errors.append(f"{rel(path)}:{line}: extra argument '{lab}' in call to {name}(…) (its memberwise init takes: {', '.join(sorted(allowed)) or 'nothing'})")
    return errors


def rel(p):
    return os.path.relpath(p, os.path.join(ROOT, ".."))


def load(root):
    files = []
    for d, dirs, names in os.walk(root):
        # Match the app target. Vendored packages have their own source namespace.
        dirs[:] = [name for name in dirs if not name.startswith(".") and name != "Vendor"]
        for f in sorted(names):
            if f.endswith(".swift"):
                p = os.path.join(d, f)
                with open(p, encoding="utf-8") as h:
                    files.append((p, drop_if_alternatives(strip(h.read()))))
    return files


TOP_TYPE_RE = re.compile(r"^[ \t]*(?:@" + IDENT + r"(?:\([^)\n]*\))?\s+)*((?:(?:public|internal|open|final|private|fileprivate|indirect|nonisolated)\s+)*)(struct|class|enum|actor|protocol|typealias)\s+(" + IDENT + r")\b", re.M)


def duplicate_types(files):
    """Two file-scope types with one name: Xcode stops with 'invalid redeclaration' and every
    use of the name turns ambiguous (build 169: a window FacePlate beside the UI FacePlate).
    private / fileprivate types are local to their file and may repeat across files."""
    public, local, errors = {}, {}, []
    for path, code in files:
        for m in TOP_TYPE_RE.finditer(code):
            mods, kind, name = m.group(1), m.group(2), m.group(3)
            if name in ("var", "let", "func", "subscript", "init"): continue
            if enclosing(code, path, m.start(2)) is not None: continue
            line = code.count("\n", 0, m.start(2)) + 1
            here = (path, line)
            if re.search(r"\b(private|fileprivate)\b", mods):
                other = public.get(name) or local.get((name, path))
                local.setdefault((name, path), here)
            else:
                other = public.get(name) or next((v for k, v in local.items() if k[0] == name), None)
                public.setdefault(name, here)
            if other:
                errors.append(f"{rel(path)}:{line}: invalid redeclaration of type '{name}' (first at {rel(other[0])}:{other[1]})")
    return errors


BARE_CG_RE = re.compile(r"\bCG(?:Size|Point|Rect|Vector)\([^()]*:\s*\.(greatestFiniteMagnitude|infinity|pi|leastNormalMagnitude|leastNonzeroMagnitude|ulpOfOne)\b")


def bare_cg_constants(files):
    """CGSize(width: .greatestFiniteMagnitude, …): on the iPad CGSize takes CGFloat, Double and
    Int, so a bare floating constant is ambiguous (build 172); Linux has one init and compiles it."""
    errors = []
    for path, code in files:
        for m in BARE_CG_RE.finditer(code):
            line = code.count("\n", 0, m.start()) + 1
            errors.append(f"{rel(path)}:{line}: ambiguous use of '{m.group(1)}' on the iPad: write CGFloat.{m.group(1)}")
    return errors


def run(files):
    types = scan(files)
    return duplicate_properties(types) + initializer_arguments(types, files) + duplicate_types(files) + bare_cg_constants(files)


def self_test():
    bad = [("A.swift", strip('''
struct Ruler: View {
    let map: Int
    let width: Double
    var body: some View { Text("x") }
}
struct Page: View {
    private var shown: [Int] { [] }
    var body: some View { Ruler(map: 1, snap: 2, width: 3) }
}
extension Page {
    private var shown: Int { 0 }
}
'''))]
    good = [("B.swift", strip('''
struct Ruler: View {
    let map: Int
    var snap: Int = 0
    @State private var hover = false
    var body: some View { Text("a: \\(f(x: 1))") }
}
struct Page: View {
    private var shown: [Int] { [] }
    private var deckSong: Int { 0 }
    var body: some View { Ruler(map: 1, snap: 2) }
}
'''))]
    bad += [("C.swift", strip("struct FacePlate: Equatable { let size: Int }\n")),
            ("G.swift", strip("let s = CGSize(width: .greatestFiniteMagnitude, height: 1)\n")),
            ("F.swift", strip("struct FacePlate<Content: View>: View { var body: some View { Text(\"x\") } }\n"))]
    good += [("D.swift", strip("private struct Local { let a: Int }\nenum Holder { struct Ruler { let x: Int } }\nfinal class Box { class var shared: Int { 0 } }\n")),
             ("E.swift", strip("private struct Local { let b: Int }\n"))]
    control = '''
struct Control {
    init(_ id: String, size: Double = 44, format: Int = 0, labelSize: Double = 10) {}
}
'''
    bad += [("Order.swift", strip(control + '''
let knob = Control("pitch", size: 50, labelSize: 10.5, format: max(0, 1))
'''))]
    good += [("Order.swift", strip(control + '''
let knob = Control("pitch", format: max(0, 1), labelSize: 10.5)
let defaults = Control("pitch")
struct Overloaded {
    init(first: Int, second: Int) {}
    init(second: String, first: String) {}
}
let overload = Overloaded(second: "a", first: "b")
// Unknown signatures are left to the compiler, not misreported as ordering errors.
let unknown = Control("pitch", future: 1)
'''))]
    e_bad, e_good = run(bad), run(good)
    ok = any("extra argument 'snap'" in e for e in e_bad) and any("redeclaration of 'shown'" in e for e in e_bad) \
        and any("redeclaration of type 'FacePlate'" in e for e in e_bad) \
        and any("arguments out of order in call to Control" in e for e in e_bad) \
        and any("ambiguous use of 'greatestFiniteMagnitude'" in e for e in e_bad) and not e_good
    print("uicalls self-test:", "pass" if ok else "FAIL", e_bad, e_good)
    return ok


def duplicate_file_names(files):
    """Xcode requires unique source basenames within the app target."""
    seen, errors = {}, []
    for path, _ in files:
        name = os.path.basename(path)
        if name == "Package.swift":
            continue
        if name in seen:
            errors.append(f"filename {name} used twice: {rel(seen[name])} and {rel(path)}")
        else:
            seen[name] = path
    return errors

def main():
    if not self_test(): return 1
    files = load(ROOT)
    errors = run(files) + duplicate_file_names(files)
    for e in errors: print(e)
    print(f"uicalls: {len(files)} files, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
