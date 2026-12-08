#!/usr/bin/env python3
"""Ownership-cycle scan over every Swift source (no Xcode).

A retain cycle in Swift comes from an object keeping something that keeps the object. The shapes
that make one in this code base, each checked here:
  1. A closure that is stored for later (NotificationCenter block observers, Combine sinks,
     block timers, dispatch source handlers, KVO observe) and uses `self` without capturing it
     weak or unowned: the centre / subscription / timer keeps the closure, the closure keeps self.
  2. A display link or target-action timer aimed at `self`: the run loop keeps the link, the link
     keeps self, until `invalidate()` is called; a file that makes one must invalidate it.
  3. A `delegate` / `dataSource` property declared without `weak` in a class: the delegate
     usually owns the object back.
Prints every finding with file:line and exits 1 if there are any.
Usage: scan.py <app folder>
"""
import os, re, sys

root = sys.argv[1]
STORED = re.compile(r'addObserver\(forName:|\.sink\s*(\(|\{)|Timer\.scheduledTimer\(withTimeInterval|'
                    r'Timer\(timeInterval:[^)]*repeats:|setEventHandler\s*(\(|\{)|\.observe\(\\')
TARGET = re.compile(r'(CADisplayLink|Timer)\((target|timeInterval:[^)]*target): self')
DELEGATE = re.compile(r'^\s*(?:(?:private|fileprivate|internal|public)(?:\(set\))?\s+)*var\s+(delegate|dataSource)\s*:\s*\w')
SELF = re.compile(r'(?<![\w.])self(?!\w)')
WEAK = re.compile(r'\[[^\]]*\b(weak|unowned)\s+self\b[^\]]*\]')

def closure_after(text, start):
    """The text of the first closure body opening after `start` on the call (None if the call
    passes a named function instead)."""
    depth = 0
    i = start
    while i < len(text):
        c = text[i]
        if c == '(':
            depth += 1
        elif c == ')':
            depth -= 1
            if depth < 0:
                # end of the call: a trailing closure may follow
                j = i + 1
                while j < len(text) and text[j] in ' \t':
                    j += 1
                if j < len(text) and text[j] == '{':
                    i = j
                    break
                return None
        elif c == '{':
            break
        elif c == '\n' and depth <= 0 and i > start:
            # trailing closure on the same line only
            return None
        i += 1
    if i >= len(text) or text[i] != '{':
        return None
    depth = 0
    for k in range(i, len(text)):
        if text[k] == '{':
            depth += 1
        elif text[k] == '}':
            depth -= 1
            if depth == 0:
                return text[i:k + 1]
    return text[i:]

def strip_comments(src):
    src = re.sub(r'/\*.*?\*/', lambda m: re.sub(r'[^\n]', ' ', m.group(0)), src, flags=re.S)
    return re.sub(r'//[^\n]*', lambda m: ' ' * len(m.group(0)), src)

findings = []
files = 0
for dirpath, _, names in os.walk(root):
    for n in names:
        if not n.endswith('.swift'):
            continue
        path = os.path.join(dirpath, n)
        rel = os.path.relpath(path, root)
        files += 1
        src = strip_comments(open(path, encoding='utf-8').read())
        line = lambda pos: src.count('\n', 0, pos) + 1
        # 1. stored closures
        for m in STORED.finditer(src):
            body = closure_after(src, m.start())
            if body is None:
                continue
            cap = re.match(r'\{\s*(\[[^\]]*\])', body)
            head = cap.group(1) if cap else ''
            if SELF.search(body) and not WEAK.search(head):
                # A nested closure's own [weak self] doesn't help the outer one.
                findings.append(f'{rel}:{line(m.start())}: stored closure keeps self strongly (capture [weak self])')
        # 2. display links / target timers aimed at self
        if TARGET.search(src) and '.invalidate()' not in src:
            m = TARGET.search(src)
            findings.append(f'{rel}:{line(m.start())}: link or timer targets self and is never invalidated')
        # 3. strong delegates in classes
        if re.search(r'\bclass\s+\w+', src):
            for i, l in enumerate(src.split('\n'), 1):
                if DELEGATE.search(l) and 'weak' not in l and 'unowned' not in l:
                    findings.append(f'{rel}:{i}: {DELEGATE.search(l).group(1)} kept strongly (declare it weak)')

for f in findings:
    print('  ' + f)
print(f'cycles: {files} files, {len(findings)} findings')
sys.exit(1 if findings else 0)
