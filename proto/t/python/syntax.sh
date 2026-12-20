#!/bin/sh
# SPDX-License-Identifier: MIT
# The python frontend's accept/reject matrix: each case of t/python/syntax/expect.txt (CPython 3.13's verdict,
# recorded by syntax/record.py) is checked with one `dialectsh --dialect python --check` over all of them. Needs no
# CPython. A case in syntax/xfail.txt must differ from CPython (it is a known gap); one that now agrees is reported so
# its line can go. A release build runs it too, from its embedded library.
set -eu
D=${1:-build/dialectsh}
case $D in /*) ;; */*) D=$PWD/$D;; esac
P=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
trap 'exit 1' HUP INT TERM
tab=$(printf '\t')
n=0
grep -v '^#' "$P/syntax/expect.txt" | while IFS=$tab read -r verdict name src; do
  n=$((n + 1))
  case $name in
    control/*) cp "$P/$src" "$T/$n.py";;
    *) printf '%b\n' "$src" > "$T/$n.py";;
  esac
  printf '%s %s %s\n' "$n" "$verdict" "$name" >> "$T/list"
done
st=0
(cd "$T" && "$D" --dialect python --check $(cut -d' ' -f1 list | sed 's/$/.py/')) > "$T/out" 2> "$T/err" || st=$?
if [ "$st" -gt 1 ] || [ -s "$T/err" ]; then
  echo "BAD python syntax: --check status $st"
  cat "$T/err"
  exit 1
fi
failed=0
while read -r i verdict name; do
  got=accept
  if grep -q "^$i\.py:" "$T/out"; then got=reject; fi
  reason=$(awk -v n="$name" '$1 == n { $1 = ""; sub(/^ /, ""); print; exit }' "$P/syntax/xfail.txt")
  if [ "$got" = "$verdict" ] && [ -z "$reason" ]; then echo "ok $name"
  elif [ "$got" = "$verdict" ]; then echo "BAD $name: agrees with CPython now; drop it from syntax/xfail.txt"
    failed=1
  elif [ -n "$reason" ]; then echo "ok $name (known: $got, CPython $verdict: $reason)"
  else echo "BAD $name: $got, CPython $verdict: $(printf '%b' "$(awk -F"$tab" -v n="$name" '$2 == n { print $3 }' "$P/syntax/expect.txt")")"
    failed=1
  fi
done < "$T/list"
exit "$failed"
