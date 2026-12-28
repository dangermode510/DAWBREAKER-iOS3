#!/usr/bin/env python3
"""Copy one of Danger Audio's apps into DAWBREAKER as a built-in plug-in, the FIRST time only.

After the first import DAWBREAKER owns Stock/<Name>/ and it is edited in place; this script
refuses to overwrite a folder that already exists (pass --replace only to start over on purpose).

Swift Playgrounds compiles the whole app as one module, so every top-level name the
incoming app shares with what is already in DAWBREAKER.swiftpm is renamed with a prefix
(word-boundary replace inside the incoming files only). The rename map is written to
Stock/<Name>/PORT_NOTES.md so the next port can see what moved.

    python3 tools/port_app.py --name RedClip --prefix RC \
        --source ../redclip/RedClip.swiftpm --exclude RedClipApp.swift AppRootView.swift ...
"""
import argparse, os, re, shutil, sys

DECL = re.compile(r'^(?:(?:public|private|fileprivate|internal|open|final|indirect|@\w+(?:\([^)]*\))?)\s+)*'
                  r'(struct|class|enum|protocol|actor|typealias|func|let|var)\s+([A-Za-z_][A-Za-z0-9_]*)', re.M)
EXT = re.compile(r'^extension\s+([A-Za-z_][A-Za-z0-9_.]*)', re.M)

def top_level_names(text):
    names = set()
    for m in DECL.finditer(text):
        names.add(m.group(2))
    return names

def swift_files(root, skip_dir=None):
    out = []
    for d, _, fs in os.walk(root):
        if skip_dir and os.path.abspath(d).startswith(os.path.abspath(skip_dir)):
            continue
        for f in fs:
            if f.endswith('.swift'):
                out.append(os.path.join(d, f))
    return out

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--name', required=True)
    ap.add_argument('--prefix', required=True)
    ap.add_argument('--source', required=True)
    ap.add_argument('--module', default='DAWBREAKER.swiftpm')
    ap.add_argument('--exclude', nargs='*', default=[])
    ap.add_argument('--rename', nargs='*', default=[], help='extra Old=New renames')
    ap.add_argument('--replace', action='store_true', help='wipe an existing Stock/<Name>/ (loses edits made in DAWBREAKER)')
    a = ap.parse_args()

    # These inputs are identifiers, never arbitrary paths or replacement-code fragments.
    ident = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
    if not ident.fullmatch(a.name) or not ident.fullmatch(a.prefix):
        ap.error("name and prefix must be identifiers")
    for extra in a.rename:
        pair = extra.split("=")
        if len(pair) != 2 or not all(ident.fullmatch(x) for x in pair):
            ap.error("rename must be OldIdentifier=NewIdentifier")
    stock = os.path.join(a.module, "Stock")
    dest = os.path.join(stock, a.name)
    if os.path.islink(stock) or os.path.islink(dest):
        ap.error("refusing symlinked Stock destination")
    if os.path.exists(dest):
        if not a.replace:
            sys.exit(f'{dest} exists: DAWBREAKER owns that code now. Edit it in place (--replace wipes those edits).')
        shutil.rmtree(dest)
    os.makedirs(dest)

    existing = set()
    for f in swift_files(a.module, skip_dir=dest):
        existing |= top_level_names(open(f, encoding='utf-8').read())

    incoming = {}
    for f in sorted(os.listdir(a.source)):
        if not f.endswith('.swift') or f in a.exclude or f == 'Package.swift':
            continue
        incoming[f] = open(os.path.join(a.source, f), encoding='utf-8').read()

    app_names = set()
    for text in incoming.values():
        app_names |= top_level_names(text)
    collisions = sorted(app_names & existing)
    renames = {n: a.prefix + n for n in collisions}
    for extra in a.rename:
        old, new = extra.split('=')
        renames[old] = new

    for f, text in incoming.items():
        out = text
        for old, new in renames.items():
            out = re.sub(r'(?<![A-Za-z0-9_.])' + re.escape(old) + r'(?![A-Za-z0-9_])', lambda _: new, out)
            # member access on the type itself (Old.something) must follow too
            out = re.sub(r'(?<![A-Za-z0-9_])' + re.escape(old) + r'\.', lambda _: new + '.', out)
        header = ('// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.\n'
                  f'// Built-in stock plug-in: ported from {a.name}. Renamed types: see Stock/{a.name}/PORT_NOTES.md.\n')
        out = re.sub(r'^// Copyright[^\n]*\n', header, out, count=1) if out.startswith('// Copyright') else header + out
        open(os.path.join(dest, a.prefix + f), 'w', encoding='utf-8').write(out)

    exts = {}
    for f, text in incoming.items():
        for m in EXT.finditer(text):
            exts.setdefault(m.group(1), []).append(f)

    notes = [f'# {a.name} port notes', '',
             f'Source: {a.source}', f'Excluded: {", ".join(a.exclude) or "(none)"}', '',
             '## Renamed top-level names (collided with the DAW or another stock plug-in)', '']
    notes += [f'- `{o}` → `{n}`' for o, n in sorted(renames.items())] or ['- (none)']
    notes += ['', '## Extensions in this app (check for duplicate members across the module)', '']
    notes += [f'- `extension {t}` in {", ".join(sorted(set(fs)))}' for t, fs in sorted(exts.items())] or ['- (none)']
    open(os.path.join(dest, 'PORT_NOTES.md'), 'w').write('\n'.join(notes) + '\n')
    print(f'{a.name}: {len(incoming)} files, {len(renames)} renames')
    for o, n in sorted(renames.items()):
        print(f'  {o} -> {n}')
    print('extensions:', ', '.join(sorted(exts)))

if __name__ == '__main__':
    main()
