# SPDX-License-Identifier: MIT
"""Record CPython 3.13's verdict on each grammar case in cases.py into expect.txt.

Run from proto/ with python3.13 -I t/python/syntax/record.py. t/python/syntax.sh then scores
dialectsh --dialect python --check against expect.txt with no CPython. The VM-limit controls in
../boundaries/control_*.py are recorded too, by file. A verdict is CPython's
compile() (the parser, the symbol table and the code generator), run nothing.
"""
from pathlib import Path
import runpy
import sys
import warnings

HERE = Path(__file__).resolve().parent


def escape(source):
    return source.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t")


def verdict(source):
    try:
        compile(source, "case.py", "exec", dont_inherit=True)
    except SyntaxError:
        return "reject"
    return "accept"


def main():
    warnings.simplefilter("ignore")
    if sys.version_info[:2] != (3, 13):
        sys.exit("record.py: run it with CPython 3.13")
    data = runpy.run_path(str(HERE / "cases.py"))
    cases = []
    for group, pairs in data["PAIRS"].items():
        for name, (good, bad) in pairs.items():
            cases += [(f"pair/{group}/{name}/good", good), (f"pair/{group}/{name}/bad", bad)]
    seen = {source for _, source in cases}
    for kind in ("EDGES", "MORE"):
        for i, source in enumerate(data[kind], 1):
            if source not in seen:
                seen.add(source)
                cases.append((f"{kind.lower()}/{i:03d}", source))
    # the VM-limit controls (boundaries/control_*.py) by file: a control/ case's SOURCE is its path from t/python
    controls = sorted((HERE.parent / "boundaries").glob("control_*.py"))
    lines = ["# SPDX-License-Identifier: MIT\n",
             f"# written by record.py with CPython {sys.version.split()[0]}: VERDICT<TAB>NAME<TAB>SOURCE (\\\\ \\n \\t)\n"]
    for name, source in cases:
        if any(ord(c) < 32 and c not in "\n\t" for c in source):
            sys.exit(f"record.py: {name}: a control character other than newline and tab")
        lines.append(f"{verdict(source)}\t{name}\t{escape(source)}\n")
    for path in controls:
        source = path.read_text(encoding="utf-8")
        lines.append(f"{verdict(source)}\tcontrol/{path.stem}\tboundaries/{path.name}\n")
    (HERE / "expect.txt").write_text("".join(lines), encoding="utf-8")
    print(f"{len(cases)} cases, {len(controls)} controls")


if __name__ == "__main__":
    main()
