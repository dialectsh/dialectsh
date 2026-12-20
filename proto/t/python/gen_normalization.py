# SPDX-License-Identifier: MIT
"""Run with python3.13 -I t/python/gen_normalization.py from proto/."""
from pathlib import Path
import unicodedata as u

assert u.unidata_version == "15.1.0"
properties = []
pairs = []
previous = None
for cp in range(0x110000):
    c = chr(cp)
    prop = (u.category(c), u.bidirectional(c), u.combining(c))
    if prop != previous:
        properties.append("%x:%s:%s:%d" % (cp, *prop))
        previous = prop
    if 0xAC00 <= cp <= 0xD7A3:  # Hangul is handled algorithmically.
        continue
    decomposition = u.decomposition(c)
    if decomposition and not decomposition.startswith("<"):
        parts = "".join(chr(int(x, 16)) for x in decomposition.split())
        reversible = len(parts) == 2 and u.normalize("NFC", parts) == c
        pairs.append(f"{cp:x}{'=' if reversible else '>'}{decomposition.replace(' ', ',')}")

with Path("lib/rt/python/normalization.lua").open("w") as out:
    print("-- SPDX-License-Identifier: MIT AND Unicode-3.0", file=out)
    print("-- Unicode 15.1 from t/python/gen_normalization.py", file=out)
    print("-- Unicode Character Database 15.1.0, Unicode-3.0 (licenses/Unicode-3.0.txt).", file=out)
    print("return {", file=out)
    for name, entries in [("properties", properties), ("pairs", pairs)]:
        print(f"  {name} = [[", file=out)
        for i in range(0, len(entries), 8):
            print(*entries[i:i+8], file=out)
        print("]],", file=out)
    print("}", file=out)
