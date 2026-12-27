#!/bin/sh
# SPDX-License-Identifier: MIT
# Work that must grow in step with its input: each case runs with N and with 4N, and the CPU time of the second may be
# at most 9 times that of the first (4 is linear, 16 is the square) plus 0.1 s. A time is the least of the runs made, up
# to three, so a loaded machine makes a case slow, not wrong. usage: t/scaling.sh [dsh]
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}"); bad=0
T=$(mktemp -d "${TMPDIR:-/tmp}/scaling.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
trap 'exit 1' HUP INT TERM
ln -s "$D" "$T/awk"; ln -s "$D" "$T/jq"
ulimit -v 4000000

# used FILE: the CPU time of the children in the output of times, in ms (0m1.23s 0m0.04s, also with three decimals)
used() { "$T/awk" 'END { n = split($0, t, /[ ms]+/); print int((t[1] * 60 + t[2] + t[3] * 60 + t[4]) * 1000) }' "$1"; }
run() {  # run WHICH COMMAND...: the least time so far of the size WHICH goes into its variable
  which=$1; shift
  ( timeout 60 "$@" > "$T/out" 2>&1; echo $? > "$T/status"; times > "$T/times" )
  now=$(used "$T/times")
  eval "[ \$$which -le $now ] || $which=$now"
}
# s NAME N WANT MAKE COMMAND...: the awk statements MAKE print the source for n; WANT is what the case prints with 4N
s() {
  name=$1 n=$2 want=$3 make=$4; shift 4
  for size in 1 4; do
    "$T/awk" -v n=$((n * size)) "function rep(s, k,  r) { r = \"\"; while (k > 0) { if (k % 2) r = r s; s = s s; k = int(k / 2) } return r }
      BEGIN { $make }" > "$T/in$size"
  done
  small=999999 large=999999 try=0
  while [ $try -lt 3 ]; do
    run small "$@" "$T/in1"
    run large "$@" "$T/in4"
    [ "$(cat "$T/out")/$(cat "$T/status")" = "$want/0" ] || break
    [ $large -le $((9 * small + 100)) ] && { echo "ok $name"; return; }
    try=$((try + 1))
  done
  echo "BAD $name: $small ms for $n, $large ms for $((4 * n)); status $(cat "$T/status"), $(head -c 300 "$T/out")"; bad=1
}
sum='print "echo $((" rep("1+", n) "0))"'
# (a node of the parsed text once held a copy of all that followed it: 4 GB were not enough for the larger size)
s bash-arithmetic 25000 100000 "$sum" "$D" --dialect bash
s zsh-arithmetic 25000 100000 "$sum" "$D" --dialect zsh
# (the expansions' places are looked up in order, not each time from the first)
s bash-expansions 4000 16000 'print "x=1; echo $((" rep("$x+", n) "0))"' "$D" --dialect bash
s dsh-strings 5000 done 'print "val a = [" rep("\"a b\", ", n) "\"\"]; println(\"done\")"' "$D" --dialect dsh
s nu-closures 8000 32000 'print "[" rep("{|x| $x + 1} ", n) "] | length"' "$D" --dialect nu
s jq-captures 7500 30000 'print "\"" rep("\303\251", n) "\""' "$T/jq" 'gsub("(?<x>.)"; .x) | length'
# a program over SIZE keys or characters
py() { name=$1 n=$2 want=$3; s "$name" "$n" "$want" "print \"SIZE = \" n; print \"$4\"" "$D" --dialect python; }
od='from collections import OrderedDict\nd = OrderedDict.fromkeys(range(SIZE))\n'
py python-popitem 10000 '[]' "${od}while d: d.popitem(last=False)\\nprint(list(d))"
py python-delete 10000 '[]' 'd = dict.fromkeys(range(SIZE))\nfor i in range(SIZE): del d[i]\nprint(list(d))'
py python-move-to-end 5000 19999 "${od}for i in range(SIZE): d.move_to_end(i, last=False)\\nprint(next(iter(d)))"
mark='chr(0x301) + chr(0x316)'
py python-normalize 16000 "64001 '\\u0316'" \
  "import unicodedata as u\\ns = u.normalize('NFD', 'a' + ($mark) * (SIZE // 2))\\nprint(len(s), ascii(s[1]))"
exit $bad
