from pathlib import Path
import ast
import subprocess
root = Path(__file__).resolve().parents[2]
scripts = [
    "codemagic/scripts/error_map.py","codemagic/scripts/whats_new.py",
    "tools/drumkits/build_kits.py","tools/drumkits/sync_breakboss.py",
    "tools/midipatterns/import_pack.py","tools/port_app.py"
]
for relative in scripts:
    source = (root / relative).read_text()
    tree = ast.parse(source,filename=relative)
    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            assert not any(k.arg == 'shell' and isinstance(k.value,ast.Constant) and k.value.value is True for k in node.keywords),relative
assert '--end-of-options' in (root / scripts[2]).read_text()
assert '--end-of-options' in (root / scripts[3]).read_text()
print('Developer command boundary checks passed (6 scripts)')
