# SPDX-License-Identifier: MIT
"""The names of HTML's character references: lib/rt/python/html_names.lua from the table the HTML standard publishes.

Run from proto/ with the file https://html.spec.whatwg.org/entities.json:
python3 -I t/python/gen_html_names.py entities.json
"""
import json
import sys
from pathlib import Path

table = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
entries = []
for name in sorted({key.strip("&;") for key in table}, key=lambda name: (name.lower(), name)):
    value = table["&" + name + ";"]["characters"]
    short = "&" + name in table
    assert not short or table["&" + name]["characters"] == value
    entries.append(name + ("!" if short else "_") + ",".join("%x" % ord(c) for c in value))

lines = [""]
for entry in entries:
    if len(lines[-1]) + len(entry) > 118:
        lines.append("")
    lines[-1] += (" " if lines[-1] else "") + entry

with Path("lib/rt/python/html_names.lua").open("w", encoding="utf-8") as out:
    print("-- SPDX-License-Identifier: MIT", file=out)
    print("-- From t/python/gen_html_names.py: the named character references of the HTML standard, each with the code points", file=out)
    print("-- it stands for. A ! instead of the _ says that the name also counts without its semicolon.", file=out)
    print("return [[", *lines, "]]", sep="\n", file=out)
