#!/bin/sh
# SPDX-License-Identifier: MIT
# Curated first-party checks; no reference programs, Python, network or VMs. MIT
# Usage from proto/: t/check.sh [build/dialectsh] (a dev or release build); add --selftest to test the gate.
# The suites run the binary under its old name dsh (sh by default, dialectsh script for a .dsh file):
# a binary under another name is reached through a symbolic link dsh in the temporary directory.
# Logs stay beside the binary in check-logs/ (CHECK_LOGS overrides it).
set -u
case $0 in */*) cd "${0%/*}/.." || exit 2;; esac
P=$PWD
D=${1:-build/dialectsh}
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
case $D in /*) ;; *) D=$PWD/$D;; esac
[ -x "$D" ] || { echo "check: no executable $D" >&2; exit 2; }
ulimit -v 4000000
if (ulimit -u 9000) 2>/dev/null; then ulimit -u 9000; fi
# the fixture deeper than PATH_MAX (t/dsh/untrusted.sh) is removed by the bundled rm, which holds a descriptor per
# level: 1024 open files (pam_limits' default soft limit, as after su on Debian and Ubuntu) is too few
if [ "$(ulimit -n)" != unlimited ] && [ "$(ulimit -n)" -lt 4096 ] && (ulimit -n 4096) 2>/dev/null; then ulimit -n 4096; fi
# Linux's base shell/utilities do fixture work, never serve as reference oracles.
T=$(mktemp -d /tmp/dc.XXXXXX) || exit 2
trap 'rm -rf "$T"' 0
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$T/home" "$T/cache" || exit 2
TMPDIR=$T HOME=$T/home XDG_CACHE_HOME=$T/cache LC_ALL=C TZ=UTC
export TMPDIR HOME XDG_CACHE_HOME LC_ALL TZ
unset DSH_POLICY DSH_LIB DSH_UNTRUSTED DSH_OWNED DSH_STATS DSH_NOCACHE DSH_TESTNOMEM DSH_BLOCK_PATH
# the host-fallback gate (t/fallback.sh, CODE-SHAPE.md "Wiring"): every suite runs with a built-in utility's
# hand-over to the host's program of its name refused, unless t/fallback.allow lists it; the suite fallback, last,
# fails on any refusal in the log
DSH_NOFALLBACK=1 DSH_FALLBACK_ALLOW=$P/t/fallback.allow DSH_FALLBACK_LOG=$T/fallback.log
export DSH_NOFALLBACK DSH_FALLBACK_ALLOW DSH_FALLBACK_LOG
: > "$DSH_FALLBACK_LOG" || exit 2  # created here: a log the gate cannot write is then a missing one (t/fallback.sh)
LOGS=${CHECK_LOGS:-${D%/*}/check-logs}
case ${D##*/} in dsh) ;; *) mkdir -p "$T/bin" && ln -s "$D" "$T/bin/dsh" || exit 2; D=$T/bin/dsh;; esac
mkdir -p "$LOGS" || exit 2
ok=0 bad=0 skip=0 total=0
suite_timeout=${CHECK_TIMEOUT:-300}  # per suite; a loaded host can triple the measured 25-50 s
suite() {
  name=$1; shift
  total=$((total + 1))
  log=$LOGS/$name.log
  start=$(date +%s)
  mkdir -p "$T/$name" || exit 2
  (cd "$T/$name" && timeout -k 2 "$suite_timeout" "$@") > "$log" 2>&1; status=$?
  counts=$(awk '/^ok([[:space:]:]|$)/{o++} /^(BAD|bad|FAIL|not ok)([[:space:]:]|$)/{b++} /^skip([[:space:]:]|$)/{s++} END{printf "ok=%d bad=%d skip=%d", o,b,s}' "$log")
  seconds=$(( $(date +%s) - start ))
  if [ "$status" = 0 ] && grep -Eq '^skip([[:space:]:]|$)' "$log" &&
    ! grep -Eq '^(ok|BAD|bad|FAIL|not ok)([[:space:]:]|$)' "$log"; then
    echo "$name: $counts (${seconds}s)"
    skip=$((skip + 1))
  elif [ "$status" != 0 ] || grep -Eq '^(BAD|bad|FAIL|not ok)([[:space:]:]|$)' "$log" || ! grep -Eq '^ok([[:space:]:]|$)' "$log"; then
    echo "$name: $counts (${seconds}s) FAILED (status=$status; $log)"
    bad=$((bad + 1))
  else
    echo "$name: $counts (${seconds}s)"
    ok=$((ok + 1))
  fi
}
if [ "${2:-}" = --selftest ]; then
  suite_timeout=1
  suite pass sh -c 'echo ok fixture'
  suite assertion sh -c 'printf "ok fixture\nBAD\tfixture\n"'
  suite status sh -c 'echo ok fixture; exit 3'
  suite empty sh -c ':'
  suite crash sh -c 'exit 2'
  suite timedout sh -c 'sleep 3'
  suite skipped sh -c 'echo skip fixture'
  [ "$ok/$bad/$skip/$total" = 1/5/1/7 ] || exit 1
  echo "ok check selftest (pass, assertion, status, empty, crash, timeout, skip)"
  exit 0
fi
suite entrymatrix sh "$P"/t/entrymatrix.sh "$D"
suite utility-options sh "$P"/t/utility-options.sh "$D"
suite dsh sh "$P"/t/dsh/run.sh "$D"
suite zsh-scripts sh "$P"/t/zsh/scripts.sh "$D"
# the experimental python frontend (spec/20-python.md), in both builds; no CPython needed
suite python sh "$P"/t/python/run.sh "$D"
suite python-syntax sh "$P"/t/python/syntax.sh "$D"  # the accept/reject matrix against CPython's recorded verdicts
suite untrusted sh "$P"/t/dsh/untrusted.sh "$D"
suite untrusted3 sh "$P"/t/dsh/untrusted3.sh "$D"
suite hookdemand sh "$P"/t/hookdemand.sh "$D"  # signals reach Lua busy loops (the VM poll, core/vp_hook.c)
suite values sh "$P"/t/dsh/values.sh "$D"
mkdir -p "$T/bash-bin" && ln -s "$D" "$T/bash-bin/bash" || exit 2
suite bash-loop sh "$P"/t/bash/loop.sh "$T/bash-bin/bash"  # a CHLD-trap and jobs case 24 times: no crash, no lost trap
suite crash sh "$P"/t/crash.sh "$D"  # the crash report (core/vp_crash.c); its crash cases need DSH_TESTAPPLETS=1
suite membudget sh "$P"/t/membudget.sh "$D"
suite release sh "$P"/t/release.sh "$D"
suite usand sh "$P"/t/usand.sh
suite drift sh "$P"/t/drift.sh "$D"
suite blocks "$D" --dialect lua "$P"/t/dsh/blocks.lua
suite sanitize "$D" --dialect lua "$P"/t/dsh/sanitize.lua
suite prompt env PROTO="$PWD" "$D" --dialect lua "$P"/t/dsh/prompt.lua
suite sock "$D" --dialect lua "$P"/t/sock.lua  # the server and datagram sockets (core/vp_sock.c, core/vp_dgram.c), loopback only
suite table-store "$D" --dialect lua "$P"/t/table/store.lua
suite table-own "$D" --dialect lua "$P"/t/table/own.lua
suite table-cross "$D" --dialect lua "$P"/t/table/xcross.lua
suite table-dsh-cross "$D" --dialect lua "$P"/t/table/xdsh.lua
suite install sh "$P"/t/install.sh "$D"
suite jq-compat sh "$P"/t/jq/compat.sh "$D"
suite shape sh "$P"/t/shape.sh  # the code-shape gate (CODE-SHAPE.md); needs no binary
suite shape-test sh "$P"/t/shape-test.sh  # the gate's own tests, under each awk installed (BusyBox's on Alpine)
suite fallback sh "$P"/t/fallback.sh "$D" "$T/fallback.log"  # the host-fallback gate: its test, and the suites' log
printf 'check: %d suites, ok=%d bad=%d skip=%d\n' "$total" "$ok" "$bad" "$skip"
[ "$bad" = 0 ]
