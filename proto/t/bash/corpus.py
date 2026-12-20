# SPDX-License-Identifier: MIT
"""Run python3 t/bash/corpus.py DIRECTORY from proto after a development build.
Only pass shell sources to -n and the compiler. Never invoke generated chunks.
"""
from collections import Counter
import os
from pathlib import Path
import subprocess
import sys


def check(*args):
    result = subprocess.run(
        ["setsid", "timeout", "-k", "1", "10", *args],
        stdin=subprocess.DEVNULL, capture_output=True,
        env={k: v for k, v in os.environ.items() if k not in ("BASH_ENV", "ENV")},
    )
    status = result.returncode
    if status == 124:
        counts["timeouts"] += 1
    elif status < 0 or status >= 128:
        counts["crashes"] += 1
    return status, (result.stderr + result.stdout).decode(errors="replace").strip()


counts = Counter(files=0, bash=0, dialectsh=0, mismatches=0, crashes=0, timeouts=0,
                 compiled=0, compile_errors=0, multi_chunk_dumps=0)
for path in sorted(Path(sys.argv[1]).resolve().rglob("*")):
    if not path.is_file():
        continue
    counts["files"] += 1
    bash, reference = check("/bin/bash", "-n", path)
    ours, diagnostic = check("build/dsh", "--dialect", "bash", "-n", path)
    counts["bash"] += bash == 0
    counts["dialectsh"] += ours == 0
    if bash != ours or bash not in (0, 2):
        counts["mismatches"] += 1
        print(f"{path} bash={bash} dialectsh={ours}", reference, diagnostic)
    if not ours:
        status, message = check("build/hostlua", "t/bash/load-units.lua", path)
        if status:
            counts["compile_errors"] += 1
            print(f"{path} compile status={status}", message)
        else:
            counts["compiled"] += 1
            if message:
                counts["multi_chunk_dumps"] += 1
                print(path, "combined dump only", message)

print(" ".join(f"{key}={value}" for key, value in counts.items()))
sys.exit(int(not counts["files"] or counts["mismatches"] or counts["compile_errors"]))
