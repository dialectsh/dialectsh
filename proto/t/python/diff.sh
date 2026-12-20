#!/bin/sh
# SPDX-License-Identifier: MIT
# The experimental python frontend against CPython 3.13 (t/python/differential.py): the handwritten fixtures, then
# generated ones. Run from proto/ by t/suites.sh; prints "skip" without CPython 3.13. A release build runs it too.
D=${1:-build/dialectsh}
PY=
for p in python3.13 python3; do
  if command -v "$p" >/dev/null 2>&1 && "$p" -c 'import sys; sys.exit(sys.version_info[:2] != (3, 13))' 2>/dev/null
  then PY=$p; break; fi
done
[ -n "$PY" ] || { echo "skip python diff: no CPython 3.13 (python3.13 or python3)"; exit 0; }
# -E -s, not -I: differential.py imports generated_cases.py from its own directory
"$PY" -E -s -B t/python/differential.py --dialect "$D" --quiet || exit
"$PY" -E -s -B t/python/differential.py --dialect "$D" --quiet --generated 360 --seed 13
