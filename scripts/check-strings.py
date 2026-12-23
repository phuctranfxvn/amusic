#!/usr/bin/env python3
"""Check that every L("…") key in app/Sources has a Vietnamese translation
with the same format specifiers, and that no translation is unused."""
import plistlib
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
sources = root / "app" / "Sources"
table_path = root / "app" / "Resources" / "Localization" / "vi.lproj" / "Amusic.strings"

keys = {}
for f in sorted(sources.rglob("*.swift")):
    for m in re.finditer(r'\bL\("((?:[^"\\]|\\.)*)"', f.read_text()):
        key = m.group(1).encode().decode("unicode_escape").encode("latin-1").decode()
        keys.setdefault(key, f.relative_to(root))

# .strings in the old ASCII-plist form: plutil turns it into XML we can parse.
import subprocess
xml = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", str(table_path)],
                     check=True, capture_output=True).stdout
table = plistlib.loads(xml)

spec = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|f|%)")
problems = []
for key, where in keys.items():
    if key not in table:
        problems.append(f"missing: {key!r} ({where})")
    elif spec.findall(key) != spec.findall(table[key]):
        problems.append(f"format mismatch: {key!r} -> {table[key]!r}")
for key in table:
    if key not in keys:
        problems.append(f"unused: {key!r}")

for p in problems:
    print(p)
print(f"{len(keys)} keys, {len(table)} translations, {len(problems)} problems")
sys.exit(1 if problems else 0)
