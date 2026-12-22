#!/bin/sh
# SPDX-License-Identifier: MIT
# Curated first-party checks; no reference programs, Python, network or VMs. MIT
# Usage from proto/: t/check.sh [-j N] [build/dialectsh] (a dev or release build); add --selftest to test the gate.
# -j N (or DSH_CHECK_JOBS=N) runs up to N suites at once; the default is half the processors, at least 1 and at
# most 8, and -j 1 runs them one after another. The summary lines come in the listed order either way. Each suite
# has a directory, HOME, XDG_CACHE_HOME, TMPDIR and host-fallback log of its own under the run's temporary
# directory, and standard input from /dev/null; the suites marked --last run after all the others have ended.
# The suites run the binary under its old name dsh (sh by default, dialectsh script for a .dsh file):
# a binary under another name is reached through a symbolic link dsh in the temporary directory.
# Logs stay beside the binary in check-logs/ (CHECK_LOGS overrides it).
set -u
case $0 in */*) cd "${0%/*}/.." || exit 2;; esac
P=$PWD
jobs=${DSH_CHECK_JOBS:-}
case ${1:-} in
-j) [ $# -ge 2 ] || { echo "check: -j needs a number" >&2; exit 2; }; jobs=$2; shift 2;;
-j*) jobs=${1#-j}; shift;;
esac
if [ -z "$jobs" ]; then
  jobs=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
  case $jobs in ''|*[!0-9]*) jobs=2;; esac
  jobs=$((jobs / 2)); [ "$jobs" -ge 1 ] || jobs=1; [ "$jobs" -le 8 ] || jobs=8
fi
case $jobs in ''|*[!0-9]*|0*) echo "check: -j wants a positive number, not '$jobs'" >&2; exit 2;; esac
D=${1:-build/dialectsh}
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
case $D in /*) ;; *) D=$PWD/$D;; esac
[ -x "$D" ] || { echo "check: no executable $D" >&2; exit 2; }
ulimit -v "${VLIMIT:-4000000}" # VLIMIT=unlimited: a sanitizer build (t/sanitize.sh)
if (ulimit -u 9000) 2>/dev/null; then ulimit -u 9000; fi
# the fixture deeper than PATH_MAX (t/dsh/untrusted.sh) is removed by the bundled rm, which holds a descriptor per
# level: 1024 open files (pam_limits' default soft limit, as after su on Debian and Ubuntu) is too few
if [ "$(ulimit -n)" != unlimited ] && [ "$(ulimit -n)" -lt 4096 ] && (ulimit -n 4096) 2>/dev/null; then ulimit -n 4096; fi
# Linux's base shell/utilities do fixture work, never serve as reference oracles.
T=$(mktemp -d /tmp/dc.XXXXXX) || exit 2
# $T/kid: the running suites' timeout processes, a file each; timeout passes the signal on to its suite
stop() { for f in "$T"/kid/*; do [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null; done; wait; }
trap 'rm -rf "$T"' 0
trap 'stop; exit 130' INT
trap 'stop; exit 143' TERM
mkdir -p "$T/env" "$T/res" "$T/kid" || exit 2
TMPDIR=$T LC_ALL=C TZ=UTC
export TMPDIR LC_ALL TZ
unset DSH_POLICY DSH_LIB DSH_UNTRUSTED DSH_OWNED DSH_STATS DSH_NOCACHE DSH_TESTNOMEM DSH_BLOCK_PATH
# the host-fallback gate (t/fallback.sh, CODE-SHAPE.md "Wiring"): every suite runs with a built-in utility's
# hand-over to the host's program of its name refused, unless t/fallback.allow lists it; the suite fallback, last,
# fails on any refusal in the log. Each suite writes a log of its own (created before it starts: a log the gate
# cannot write is then a missing one); they are joined into $T/fallback.log before the --last suites run
DSH_NOFALLBACK=1 DSH_FALLBACK_ALLOW=$P/t/fallback.allow
export DSH_NOFALLBACK DSH_FALLBACK_ALLOW
: > "$T/fallback.log" || exit 2
LOGS=${CHECK_LOGS:-${D%/*}/check-logs}
case ${D##*/} in dsh) ;; *) mkdir -p "$T/bin" && ln -s "$D" "$T/bin/dsh" || exit 2; D=$T/bin/dsh;; esac
mkdir -p "$LOGS" || exit 2
ok=0 bad=0 skip=0 total=0 shown=0 out=
suite_timeout=${CHECK_TIMEOUT:-300}  # per suite; a loaded host can triple the measured 25-50 s
# started first, longest first (seconds measured serially), so that the longest one does not start last
first="dsh bash-loop python untrusted untrusted-flag hookdemand drift values"
# quote ARG...: each argument in single quotes, for eval
quote() { for a; do printf "'%s' " "$(printf '%s\n' "$a" | sed "s/'/'\\\\''/g")"; done; }
# suite [--last] NAME COMMAND...: register a suite; run_all runs them
suite() {
  when=any
  [ "$1" = --last ] && { when=last; shift; }
  total=$((total + 1))
  eval "name_$total=\$1 when_$total=\$when"
  shift
  eval "cmd_$total=\$(quote \"\$@\")"
}
# run_one I: run suite I and leave its verdict and summary line in $T/res/I
run_one() {
  eval "name=\$name_$1 cmd=\$cmd_$1"
  log=$LOGS/$name.log e=$T/env/$name
  start=$(date +%s)
  if mkdir -p "$T/$name" "$e/home" "$e/cache" "$e/tmp" && : > "$e/fallback.log"; then
    (cd "$T/$name" && HOME=$e/home XDG_CACHE_HOME=$e/cache TMPDIR=$e/tmp DSH_FALLBACK_LOG=$e/fallback.log &&
      export HOME XDG_CACHE_HOME TMPDIR DSH_FALLBACK_LOG &&
      eval "exec timeout -k 2 \"\$suite_timeout\" $cmd") < /dev/null > "$log" 2>&1 3>&- &
    echo $! > "$T/kid/$1"
    wait $!; status=$?
    rm -f "$T/kid/$1"
  else
    echo "check: cannot make the directories for $name under $T" > "$log"; status=2
  fi
  counts=$(awk '/^ok([[:space:]:]|$)/{o++} /^(BAD|bad|FAIL|not ok)([[:space:]:]|$)/{b++} /^skip([[:space:]:]|$)/{s++}
    END{printf "ok=%d bad=%d skip=%d", o,b,s}' "$log")
  seconds=$(( $(date +%s) - start ))
  if [ "$status" = 0 ] && grep -Eq '^skip([[:space:]:]|$)' "$log" &&
    ! grep -Eq '^(ok|BAD|bad|FAIL|not ok)([[:space:]:]|$)' "$log"; then
    r="skip $name: $counts (${seconds}s)"
  elif [ "$status" != 0 ] || grep -Eq '^(BAD|bad|FAIL|not ok)([[:space:]:]|$)' "$log" ||
    ! grep -Eq '^ok([[:space:]:]|$)' "$log"; then
    r="bad $name: $counts (${seconds}s) FAILED (status=$status; $log)"
  else
    r="ok $name: $counts (${seconds}s)"
  fi
  printf '%s\n' "$r" > "$T/res/$1.new" && mv "$T/res/$1.new" "$T/res/$1"
}
# show: print the verdicts that are in, in the listed order, up to the first suite still running
show() {
  while [ "$shown" -lt "$total" ] && [ -f "$T/res/$((shown + 1))" ]; do
    shown=$((shown + 1))
    read -r verdict line < "$T/res/$shown"
    echo "$line"
    eval "out=\"\$out \$name_$shown\""
    case $verdict in ok) ok=$((ok + 1));; skip) skip=$((skip + 1));; *) bad=$((bad + 1));; esac
  done
}
# start I: run suite I; with more than one job in the background, once it has a slot (a line in the fifo on
# descriptor 3), which it gives back when it ends
start() {
  if [ "$jobs" = 1 ]; then run_one "$1"; show; return; fi
  read -r _ <&3
  show
  (run_one "$1"; echo >&3) &
  eval "pid_$1=\$!"
}
# run_all: the suites in $first, the others in the listed order, then (when all have ended) the --last ones
run_all() {
  if [ "$jobs" -gt 1 ]; then
    mkfifo "$T/slots" && exec 3<>"$T/slots" || exit 2
    k=0; while [ "$k" -lt "$jobs" ]; do echo; k=$((k + 1)); done >&3
  fi
  order=
  for n in $first; do
    i=1; while [ "$i" -le "$total" ]; do
      eval "[ \"\$name_$i/\$when_$i\" = \"$n/any\" ]" && order="$order $i"
      i=$((i + 1))
    done
  done
  i=1; while [ "$i" -le "$total" ]; do
    case " $order " in *" $i "*) ;; *) eval "[ \"\$when_$i\" = any ]" && order="$order $i";; esac
    i=$((i + 1))
  done
  for i in $order; do start "$i"; done
  i=1; while [ "$i" -le "$total" ]; do
    eval "[ \"\$when_$i\" = last ]" && break
    eval "p=\${pid_$i:-}"; [ -n "$p" ] && wait "$p"; show
    i=$((i + 1))
  done
  wait
  cat "$T"/env/*/fallback.log > "$T/fallback.log" 2>/dev/null
  i=1; while [ "$i" -le "$total" ]; do
    eval "[ \"\$when_$i\" = last ]" && { run_one "$i"; show; }
    i=$((i + 1))
  done
  show
  if [ "$jobs" -gt 1 ]; then exec 3>&-; fi
}
if [ "${2:-}" = --selftest ]; then
  suite_timeout=1
  suite pass sh -c 'echo ok fixture'
  suite assertion sh -c 'printf "ok fixture\nBAD\tfixture\n"'
  suite status sh -c 'echo ok fixture; exit 3'
  suite empty sh -c ':'
  suite --last crash sh -c 'exit 2'
  suite timedout sh -c 'sleep 3'
  suite skipped sh -c "echo 'skip it'\\''s a fixture'"
  run_all
  [ "$ok/$bad/$skip/$total" = 1/5/1/7 ] || exit 1
  [ "$out" = " pass assertion status empty crash timedout skipped" ] || { echo "BAD check selftest order:$out"; exit 1; }
  echo "ok check selftest (pass, assertion, status, empty, crash, timeout, skip, order; $jobs at once)"
  exit 0
fi
suite cliberrno sh "$P"/t/cliberrno.sh "$D"  # errno left behind by a C library call that did not fail (Bionic)
suite wctab sh "$P"/t/wctab.sh "$D"  # character classes and case outside ASCII: core/wctab.c and the binary
suite entrymatrix sh "$P"/t/entrymatrix.sh "$D"
suite utility-options sh "$P"/t/utility-options.sh "$D"
suite dsh sh "$P"/t/dsh/run.sh "$D"
suite zsh-scripts sh "$P"/t/zsh/scripts.sh "$D"
# the experimental python frontend (spec/20-python.md), in both builds; no CPython needed
suite python sh "$P"/t/python/run.sh "$D"
suite python-syntax sh "$P"/t/python/syntax.sh "$D"  # the accept/reject matrix against CPython's recorded verdicts
suite untrusted sh "$P"/t/dsh/untrusted.sh "$D"
suite untrusted-flag sh "$P"/t/dsh/untrusted-flag.sh "$D"
suite hookdemand sh "$P"/t/hookdemand.sh "$D"  # signals reach Lua busy loops (the VM poll, core/vp_hook.c)
suite loopfast sh "$P"/t/loopfast.sh "$D"  # the loop runners and command short cuts keep loop semantics
suite bashfast sh "$P"/t/bashfast.sh "$D"  # the bash command and arithmetic short cuts keep bash semantics
suite policy-writers sh "$P"/t/policy-writers.sh "$D"  # every utility against a policy that denies all writes
suite expandfast sh "$P"/t/expandfast.sh "$D"  # expansions with constant parts made once keep sh and bash semantics
suite values sh "$P"/t/dsh/values.sh "$D"
mkdir -p "$T/bash-bin" && ln -s "$D" "$T/bash-bin/bash" || exit 2
suite bash-loop sh "$P"/t/bash/loop.sh "$T/bash-bin/bash"  # a CHLD-trap and jobs case 24 times: no crash, no lost trap
suite bash-trim sh "$P"/t/bash-trim.sh "$T/bash-bin/bash"
suite bash-wait-trap sh "$P"/t/bash-wait-trap.sh "$T/bash-bin/bash"
suite crash sh "$P"/t/crash.sh "$D"  # the crash report (core/vp_crash.c); its crash cases need DSH_TESTAPPLETS=1
suite membudget sh "$P"/t/membudget.sh "$D"
suite release sh "$P"/t/release.sh "$D"
suite defaultpath sh "$P"/t/defaultpath.sh "$D"
suite drift sh "$P"/t/drift.sh "$D"
suite compare sh "$P"/t/compare.sh "$D"
suite awk-arrays sh "$P"/t/awk-arrays.sh "$D"
suite awk-location sh "$P"/t/awk-location.sh "$D"
suite awk-pipe sh "$P"/t/awk-pipe.sh "$D"
suite awk-regex sh "$P"/t/awk-regex.sh "$D"
suite awk-numeric sh "$P"/t/awk-numeric.sh "$D"
suite awk-lint sh "$P"/t/awk-lint.sh "$D"
suite awk-extensions sh "$P"/t/awk-extensions.sh "$D"
suite bats-signals sh "$P"/t/bats-signals.sh "$D"
suite make-rules sh "$P"/t/make-rules.sh "$D"
suite blocks "$D" --dialect lua "$P"/t/dsh/blocks.lua
suite sanitize "$D" --dialect lua "$P"/t/dsh/sanitize.lua
suite prompt env PROTO="$PWD" "$D" --dialect lua "$P"/t/dsh/prompt.lua
if [ "${DSH_SKIP_SOCKETS:-0}" = 1 ]; then
  suite sock sh -c 'echo "skip sockets unavailable"'
else
  suite sock "$D" --dialect lua "$P"/t/sock.lua  # the server and datagram sockets (core/vp_sock.c, core/vp_dgram.c), loopback only
fi
suite table-store "$D" --dialect lua "$P"/t/table/store.lua
suite table-own "$D" --dialect lua "$P"/t/table/own.lua
suite table-cross "$D" --dialect lua "$P"/t/table/xcross.lua
suite table-dsh-cross "$D" --dialect lua "$P"/t/table/xdsh.lua
suite install sh "$P"/t/install.sh "$D"
suite jq-compat sh "$P"/t/jq/compat.sh "$D"
suite sed-edit sh "$P"/t/sed-edit.sh "$D"
suite gnucompat sh "$P"/t/gnucompat.sh "$D"  # grep, sed, diffutils and patch against recorded Debian 13 GNU output
# coreutils and friends against recorded Debian 13 output; the driver is Python, which a minimal system lacks: a named
# skip there. CHECK_PYTHON=1 (one CI job sets it) makes that a failure, so the suite cannot go missing everywhere
if [ -z "${CHECK_PYTHON:-}" ] && ! command -v python3 > /dev/null; then
  suite gnu-coreutils sh -c 'echo "skip gnu-coreutils: no python3 to run it"'
else
  suite gnu-coreutils env GNU_WORK=work GNU_OK=1 python3 -I "$P"/t/gnu/run.py check "$P"/t/gnu/coreutils.cases "$P"/t/gnu/coreutils.golden "$D"
fi
suite shape sh "$P"/t/shape.sh  # the code-shape gate (CODE-SHAPE.md); needs no binary
suite shape-test sh "$P"/t/shape-test.sh  # the gate's own tests, under each awk installed (BusyBox's on Alpine)
# the host-fallback gate: its test, and the other suites' logs joined
suite --last fallback sh "$P"/t/fallback.sh "$D" "$T/fallback.log"
run_all
printf 'check: %d suites, ok=%d bad=%d skip=%d\n' "$total" "$ok" "$bad" "$skip"
[ "$bad" = 0 ]
