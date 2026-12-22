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


def write_table(stem, **fields):
    with Path(f"lib/rt/python/{stem}.lua").open("w") as out:
        print("-- SPDX-License-Identifier: MIT AND Unicode-3.0", file=out)
        print("-- Unicode Character Database via t/python/gen_normalization.py", file=out)
        print("-- Unicode-3.0 (licenses/Unicode-3.0.txt).", file=out)
        print("return {", file=out)
        for key, items in fields.items():
            print(f"  {key} = [[", file=out)
            line = ""
            for item in items:
                if len(line) + len(item) > 148:
                    print(line, file=out)
                    line = ""
                line = (line + " " + item).strip()
            if line:
                print(line, file=out)
            print("]],", file=out)
        print("}", file=out)


def properties_for(db):
    ranges, numbers = [], []
    previous = None
    for cp in range(0x110000):
        c = chr(cp)
        current = (db.east_asian_width(c), db.mirrored(c))
        if db is not u:
            current += (db.category(c), db.bidirectional(c), db.combining(c))
        if previous != current:
            ranges.append(f"{cp:x}:" + ":".join(map(str, current)))
            previous = current
        values = (db.decimal(c, None), db.digit(c, None), db.numeric(c, None))
        if any(v is not None for v in values):
            numbers.append(f"{cp:x}:" + ":".join("" if v is None else str(v) for v in values))
    return dict(ranges=ranges, numbers=numbers)


compatibility = []
for cp in range(0x110000):
    mapping = u.decomposition(chr(cp))
    if mapping.startswith("<"):
        compatibility.append(f"{cp:x}:" + mapping.replace(" ", ","))
write_table("ucd_extra", **properties_for(u), compatibility=compatibility)
write_table("ucd_legacy", **properties_for(u.ucd_3_2_0))

# Name aliases and named sequences are enumerable through the native
# namereplace handler's private code space, in Unicode file order.
aliases = []
for cp in range(0xf0000, 0x100000):
    escaped = chr(cp).encode("ascii", "namereplace").decode("ascii")
    if escaped.startswith(r"\N{"):
        name = escaped[3:-1]
        targets = ",".join(f"{ord(c):x}" for c in u.lookup(name))
        aliases.append(f"{cp:x}:{targets}:{name.replace(' ', '_')}")
write_table("ucd_aliases", aliases=aliases)
