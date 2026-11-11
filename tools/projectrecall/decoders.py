#!/usr/bin/env python3
"""Every hand-written `init(from decoder:)` in the app must read back every stored field its
type saves, or that setting is written to the project file and silently lost when the song
opens again (or is recovered). Finds each type with a custom decoder, lists the type's stored
`var`/`let` properties that the synthesized encoder writes (CodingKeys), and fails when the
decoder never names one of them. A field that is deliberately not read back must say so on its
declaration line with `// not decoded: <why>`.
Usage: decoders.py <app folder>"""
import os, re, sys

app = sys.argv[1]
sources = {}
for root, _, files in os.walk(app):
    if "/Tests" in root:
        continue
    for f in files:
        if f.endswith(".swift"):
            p = os.path.join(root, f)
            sources[p] = open(p, encoding="utf-8").read()

def body_at(text, start):
    """The text of the { … } block whose opening brace is at or after `start`."""
    i = text.index("{", start)
    depth = 0
    for j in range(i, len(text)):
        if text[j] == "{": depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return text[i + 1:j]
    return text[i + 1:]

def top_level_lines(block):
    """Lines of a type body at its own nesting level (not inside methods or nested types)."""
    out, depth, line = [], 0, ""
    for ch in block:
        if ch == "{":
            if depth == 0: out.append(line)
            depth += 1; line = ""
        elif ch == "}":
            depth -= 1; line = ""
        elif ch == "\n":
            if depth == 0: out.append(line)
            line = ""
        else:
            line += ch
    if depth == 0 and line: out.append(line)
    return out

decl = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal|fileprivate|private|private\(set\))\s+)*(var|let)\s+(\w+)\s*(:[^={]+)?(=.*)?$")
type_decl = re.compile(r"\b(struct|class|enum)\s+(\w+)[^{]*\{")

def stored_fields(name):
    fields = []
    for p, text in sources.items():
        for m in type_decl.finditer(text):
            if m.group(2) != name or m.group(1) == "enum":
                continue
            block = body_at(text, m.end() - 1)
            for raw in top_level_lines(block):
                line = raw.split("//")[0] if "not decoded:" not in raw else raw
                if "static " in line or "not decoded:" in line:
                    continue
                d = decl.match(line)
                if not d:
                    continue
                kind, field, typ, value = d.groups()
                # A computed property (`var x: T {`) ends its line at the brace: top_level_lines
                # cut it there, so a declaration with a type and no value whose next char was a
                # brace is computed. Detect by looking it up in the source.
                pat = re.compile(r"(var|let)\s+" + field + r"\s*:[^=\n{]*\{")
                if kind == "var" and value is None and pat.search(block):
                    continue
                if kind == "let" and value is not None:
                    continue   # a let with a value is never decoded (not in CodingKeys)
                fields.append(field)
    return fields

custom_keys = {}
fail = 0
checked = 0
for p, text in sources.items():
    for m in re.finditer(r"init\(from decoder: Decoder\) throws", text):
        # The enclosing type: nearest preceding `extension X` / `struct X` at column 0 or 4.
        head = text[:m.start()]
        # The innermost type (or extension) whose braces hold the decoder.
        owner = None
        for o in re.finditer(r"^\s*(?:extension|struct|final class|class)\s+(\w+)[^{\n]*\{", head, re.M):
            if len(body_at(text, o.end() - 1)) + o.end() > m.start():
                owner = o.group(1)
        if owner is None:
            continue
        body = body_at(text, m.end())
        # Types with their own CodingKeys enum list exactly what is saved.
        ck = None
        for t in sources.values():
            mm = re.search(r"\b(?:struct|class)\s+" + owner + r"\b[^{]*\{", t)
            if mm:
                tb = body_at(t, mm.end() - 1)
                k = re.search(r"enum CodingKeys[^{]*\{", tb)
                if k:
                    ck = set(re.findall(r"case\s+([\w ,]+)", body_at(tb, k.end() - 1)))
                    ck = {x.strip() for line in ck for x in line.split(",")}
                    ck = {x.split("=")[0].strip() for x in ck if x}
        fields = stored_fields(owner)
        if ck is not None:
            fields = [f for f in fields if f in ck]
        if not fields:
            continue
        checked += 1
        missing = [f for f in fields if not re.search(r"\b" + f + r"\b", body)]
        if missing:
            fail = 1
            print(f"  FAIL {os.path.relpath(p, app)}: {owner}'s decoder never reads {', '.join(missing)} (saved, then lost on open)")
print(f"  decoders checked: {checked}")
sys.exit(fail)
