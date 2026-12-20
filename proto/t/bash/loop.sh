#!/bin/sh
# SPDX-License-Identifier: MIT
# t/bash/loop.sh [build/bash] [case...]: run each differential case under our bash alone, LOOP_N times (24), and fail
# on a crash (a status from a signal, or the crash report's line) or on output, errors or a status that differ from
# the first run. Races between the CHLD trap, the locale and job teardown show up as a rare crash or a lost trap, not
# as a wrong answer every time: 24 runs catch a 1-in-8 crash 96 times in 100. The default case is chld-locale-jobs,
# whose oracle (bash 5.3) crashes now and then itself (t/bash/run.sh runs it again then); ours must never. MIT
from=$PWD
cd "$(dirname "$0")" || exit 2
here=$PWD
B=${1:-$here/../../build/bash}
[ $# -gt 0 ] && shift
case $B in /*) ;; *) B=$from/$B;; esac
[ -x "$B" ] || { echo "bash loop: $B missing" >&2; exit 2; }
[ $# -gt 0 ] || set -- cases/chld-locale-jobs.sh
ulimit -v ${VLIMIT:-4000000}; ulimit -u 9000 2>/dev/null || ulimit -p 9000
LANGUAGE=C; export LANGUAGE
tmp=$(mktemp -d "${TMPDIR:-/tmp}/dshloop.XXXXXX") || exit 2
trap 'chmod -R u+rwx "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
HOME=$tmp/home; mkdir "$HOME"; export HOME
bad=0
for c; do
  case $c in /*) ;; cases/*) c=$here/$c;; *) c=$from/$c;; esac
  n=$(basename "$c" .sh) i=0 nbad=0
  while [ $i -lt "${LOOP_N:-24}" ]; do i=$((i + 1))
    rm -rf "$tmp/w"; mkdir "$tmp/w"
    ( cd "$tmp/w" && exec timeout -k 3 ${WATCHDOG:-20} "$B" "$c" ) >"$tmp/out" 2>"$tmp/err" </dev/null
    echo "$?" >"$tmp/st"
    why=
    if [ "$(cat "$tmp/st")" -ge 124 ]; then why="status $(cat "$tmp/st")"
    elif grep -q "crash (SIG" "$tmp/err"; then why="crash report"
    elif [ $i = 1 ]; then for k in out err st; do cp "$tmp/$k" "$tmp/first.$k"; done
    else for k in out err st; do cmp -s "$tmp/first.$k" "$tmp/$k" || why="$why $k differs from run 1"; done; fi
    if [ -n "$why" ]; then nbad=$((nbad + 1)); echo "BAD $n run $i:$why" | sed 's/: */: /'
      head -c 2000 "$tmp/err"; [ -f "$tmp/first.out" ] && diff "$tmp/first.out" "$tmp/out" | head -10; fi
  done
  if [ $nbad = 0 ]; then echo "ok $n: $i runs alike"; else bad=1; echo "BAD $n: $nbad of $i runs"; fi
done
exit $bad
