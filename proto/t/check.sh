#!/bin/sh
# SPDX-License-Identifier: MIT
# The test runner. By default the curated first-party checks: no reference programs, Python, network or VMs. MIT
# Usage from proto/: t/check.sh [-j N] [build/dialectsh] (a dev or release build); add --selftest to test the gate.
#   --full            the complete gate: also every suite of t/full/list.sh (reference programs, Python, compilers,
#                     a terminal multiplexer); development tree only. t/suites.sh is the same thing
#   --release BINARY  with --full: the default checks once more on this (release) binary, as suites named rel-NAME
#   --only NAME,...   of all these the named suites only; not a complete run
#   --list            print the suites (name, tab, command) and stop
# -j N (or DSH_CHECK_JOBS=N) runs up to N suites at once; the default is half the processors, at least 1 and at
# most 8, and -j 1 runs them one after another. The summary lines come in the listed order either way. Each suite
# has a directory, HOME, XDG_CACHE_HOME, TMPDIR and host-fallback log of its own under the run's temporary
# directory, INT and QUIT at their default action, and standard input from /dev/null; the suites marked --last run
# after all the others have ended, and those marked --alone after that, one at a time.
# The suites run the binary under its old name dsh (sh by default, dialectsh script for a .dsh file):
# a binary under another name is reached through a symbolic link dsh in the temporary directory.
# Logs stay beside the binary in check-logs/ (CHECK_LOGS overrides it), with one line per suite in results.tsv: name,
# verdict, status, seconds, the machine's load average when the suite started, summary.
# The run passes when every listed suite left exactly one complete result and none of them is bad: the last line
# counts the suites listed, passed, failed and skipped. With --full a suite must also reach the number of cases in
# t/full/floor, and may skip only when t/full/list.sh allows it.
set -u
case $0 in */*) cd "${0%/*}/.." || exit 2;; esac
P=$PWD
jobs=${DSH_CHECK_JOBS:-}
full=0 list=0 release= only=
while :; do
  case ${1:-} in
  -j) [ $# -ge 2 ] || { echo "check: -j needs a number" >&2; exit 2; }; jobs=$2; shift 2;;
  -j*) jobs=${1#-j}; shift;;
  --full) full=1; shift;;
  --list) list=1; shift;;
  --only) [ -n "${2:-}" ] || { echo "check: --only needs names" >&2; exit 2; }; only=$2; shift 2;;
  --release) [ $# -ge 2 ] || { echo "check: --release needs a binary" >&2; exit 2; }; release=$2; shift 2;;
  -*) echo "check: unknown option $1" >&2; exit 2;;
  *) break;;
  esac
done
if [ -z "$jobs" ]; then
  jobs=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
  case $jobs in ''|*[!0-9]*) jobs=2;; esac
  jobs=$((jobs / 2)); [ "$jobs" -ge 1 ] || jobs=1; [ "$jobs" -le 8 ] || jobs=8
fi
case $jobs in ''|*[!0-9]*|0*) echo "check: -j wants a positive number, not '$jobs'" >&2; exit 2;; esac
[ "$full" = 0 ] || [ -f t/full/list.sh ] || { echo "check: no t/full/list.sh: --full needs the development tree" >&2; exit 2; }
[ "$full" = 1 ] || [ -z "$release" ] || { echo "check: --release goes with --full" >&2; exit 2; }
D=${1:-build/dialectsh}
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
case $D in /*) ;; *) D=$PWD/$D;; esac
case $release in ''|/*) ;; *) release=$PWD/$release;; esac
for b in "$D" ${release:+"$release"}; do
  [ -x "$b" ] || { echo "check: no executable $b" >&2; exit 2; }
done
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
# the suites of t/full/list.sh run in the caller's locale and time zone, as a user's script would
host_locale="${LC_ALL+LC_ALL=$LC_ALL} ${TZ+TZ=$TZ}"
TMPDIR=$T LC_ALL=C TZ=UTC
export TMPDIR LC_ALL TZ
unset DSH_POLICY DSH_LIB DSH_UNTRUSTED DSH_OWNED DSH_STATS DSH_NOCACHE DSH_TESTNOMEM DSH_TESTSLOW DSH_BLOCK_PATH
# the host-fallback gate (t/fallback.sh, CODE-SHAPE.md "Wiring"): every suite runs with a built-in utility's
# hand-over to the host's program of its name refused, unless t/fallback.allow lists it; the suite fallback, last,
# fails on any refusal in the log. Each suite writes a log of its own (created before it starts: a log the gate
# cannot write is then a missing one); they are joined into $T/fallback.log before the --last suites run
DSH_NOFALLBACK=1 DSH_FALLBACK_ALLOW=$P/t/fallback.allow
export DSH_NOFALLBACK DSH_FALLBACK_ALLOW
: > "$T/fallback.log" || exit 2
LOGS=${CHECK_LOGS:-${D%/*}/check-logs}
# as_dsh DIR BINARY: print BINARY under the name dsh, through a link in the new directory DIR when it has another
as_dsh() {
  case ${2##*/} in dsh) echo "$2";; *) mkdir -p "$1" && ln -s "$2" "$1/dsh" && echo "$1/dsh";; esac
}
D=$(as_dsh "$T/bin" "$D") || exit 2
[ -z "$release" ] || release=$(as_dsh "$T/rel" "$release") || exit 2
mkdir -p "$LOGS" || exit 2
# INT and QUIT (and the terminal's stop signals) at their default action: a suite started with & inherits them ignored
. ./t/signals.sh
ok=0 bad=0 skip=0 total=0 shown=0 out= names=' ' prefix=
CHECK_TIMEOUT=${CHECK_TIMEOUT:-900}; export CHECK_TIMEOUT
suite_timeout=$CHECK_TIMEOUT  # per suite; a small hosted runner needs 300 s for one that takes 50 s here
# started first, longest first (seconds measured serially), so that the longest one does not start last
first="dsh bash-loop python untrusted untrusted-flag hookdemand drift values"
# quote ARG...: each argument in single quotes, for eval
quote() { for a; do printf "'%s' " "$(printf '%s\n' "$a" | sed "s/'/'\\\\''/g")"; done; }
# suite [OPTION...] NAME COMMAND...: register a suite; run_all runs them
#   --last, --alone   see above
#   --kind KIND       how its log is judged (judge below)
#   --time SECONDS    its own time limit
#   --host            from proto/, in the caller's locale, and without the host-fallback gate and the runtime's own
#                     dialect in a release build
#   --unlimited       no limit on the address space (a sanitizer build)
suite() {
  when=any kind=check tmo=$suite_timeout host=0 vlimit=1
  while :; do
    case $1 in
    --last) when=last;;
    --alone) when=alone;;
    --kind) kind=$2; shift;;
    --time) tmo=$2; shift;;
    --host) host=1;;
    --unlimited) vlimit=0;;
    *) break;;
    esac
    shift
  done
  case $names in *" $prefix$1 "*) echo "check: two suites are named $prefix$1" >&2; exit 2;; esac
  names="$names$prefix$1 "
  case ",$only," in ,,|*",$prefix$1,"*) ;; *) KNOWN= KNOWNSUM=; return;; esac
  total=$((total + 1))
  eval "name_$total=\$prefix\$1 when_$total=\$when kind_$total=\$kind tmo_$total=\$tmo host_$total=\$host" \
    "vlimit_$total=\$vlimit known_$total=\${KNOWN:-} knownsum_$total=\${KNOWNSUM:-}"
  shift
  eval "cmd_$total=\$(quote \"\$@\")"
  KNOWN= KNOWNSUM= # (some shells keep an assignment before a function call)
}
# judge: from a suite's kind, log and status, its verdict (ok, bad, skip), its summary and why it failed. The kinds of
# the complete gate are in t/full/judge.sh; "check": "ok NAME" lines pass, "BAD NAME" lines (or bad, FAIL, not
# ok) fail and "skip NAME" lines are counted apart, and a log of nothing but skips skips the suite
judge() {
  why=
  if [ "$kind" != check ]; then judge_kind; judge_full; return; fi
  sum=$(awk '/^ok([[:space:]:]|$)/{o++} /^(BAD|bad|FAIL|not ok)([[:space:]:]|$)/{b++} /^skip([[:space:]:]|$)/{s++}
    END{printf "ok=%d bad=%d skip=%d", o,b,s}' "$log")
  if [ "$status" = 0 ] && grep -Eq '^skip([[:space:]:]|$)' "$log" &&
    ! grep -Eq '^(ok|BAD|bad|FAIL|not ok)([[:space:]:]|$)' "$log"; then
    verdict=skip
  elif [ "$status" != 0 ] || grep -Eq '^(BAD|bad|FAIL|not ok)([[:space:]:]|$)' "$log" ||
    ! grep -Eq '^ok([[:space:]:]|$)' "$log"; then
    verdict=bad why="status=$status"
  else
    verdict=ok
  fi
  [ "$full" = 0 ] || judge_full
}
# launch: the command $cmd of suite $name, in place of this shell. Its standard input, output and error are set
launch() {
  exec 3>&- || exit 2
  HOME=$e/home XDG_CACHE_HOME=$e/cache TMPDIR=$e/tmp
  export HOME XDG_CACHE_HOME TMPDIR
  [ "$vlimit" = 0 ] || ulimit -v "${VLIMIT:-4000000}" # VLIMIT=unlimited: a sanitizer build (t/sancheck.sh)
  if [ "$host" = 1 ]; then
    cd "$P" || exit 2
    unset DSH_NOFALLBACK DSH_FALLBACK_ALLOW DSH_TEST_LUA LC_ALL TZ CHECK_LOGS CHECK_TIMEOUT DSH_CHECK_JOBS
    CASE_LINES=1; export CASE_LINES # runners that print totals add a line per case
    eval "exec env $host_locale $test_signals timeout -k 5 \"\$tmo\" $cmd"
  fi
  cd "$T/$name" || exit 2
  DSH_FALLBACK_LOG=$e/fallback.log; export DSH_FALLBACK_LOG
  eval "exec $test_signals timeout -k 2 \"\$tmo\" $cmd"
}
# run_one I: run suite I and leave its result in $T/res/I: "VERDICT SUMMARY LINE", its row of results.tsv, "end I".
# Appended, so that a suite that ran twice shows
run_one() {
  eval "name=\$name_$1 cmd=\$cmd_$1 kind=\$kind_$1 tmo=\$tmo_$1 host=\$host_$1 vlimit=\$vlimit_$1" \
    "KNOWN=\$known_$1 KNOWNSUM=\$knownsum_$1"
  log=$LOGS/$name.log e=$T/env/$name
  start=$(date +%s) load=-
  if [ -r /proc/loadavg ]; then read -r load _ < /proc/loadavg; fi
  if mkdir -p "$T/$name" "$e/home" "$e/cache" "$e/tmp" && : > "$e/fallback.log"; then
    launch < /dev/null > "$log" 2>&1 &
    echo $! > "$T/kid/$1"
    wait $!; status=$?
    rm -f "$T/kid/$1"
  else
    echo "check: cannot make the directories for $name under $T" > "$log"; status=2
  fi
  judge
  seconds=$(( $(date +%s) - start ))
  line="$name: $sum (${seconds}s)"
  [ "$verdict" != bad ] || line="$line FAILED ($why; load $load at its start; $log)"
  printf '%s %s\n%s\t%s\t%s\t%s\t%s\t%s\nend %s\n' "$verdict" "$line" \
    "$name" "$verdict" "$status" "$seconds" "$load" "$sum" "$1" >> "$T/res/$1"
}
# result I: read suite I's result into verdict, line and row; fails with "problem" set when there is not exactly one,
# complete
result() {
  problem="no result"
  [ -s "$T/res/$1" ] || return 1
  verdict= line= row= mark= more=
  { read -r verdict line; IFS= read -r row; read -r mark; read -r more; } < "$T/res/$1"
  problem="more than one result"
  [ -z "$more" ] || return 1
  problem="a truncated result"
  [ "$mark" = "end $1" ] || return 1
  case $verdict in ok|bad|skip) ;; *) return 1;; esac
}
# show: print the summary lines that are in, in the listed order, up to the first suite still running
show() {
  while [ "$shown" -lt "$total" ] && result $((shown + 1)); do
    shown=$((shown + 1))
    echo "$line"
    eval "out=\"\$out \$name_$shown\""
  done
}
# tally: when all have ended, count every listed suite once and write results.tsv. A suite without exactly one
# complete result failed, whatever became of it
tally() {
  : > "$LOGS/results.tsv" || exit 2
  i=1; while [ "$i" -le "$total" ]; do
    if result "$i"; then
      [ "$i" -le "$shown" ] || echo "$line"
    else
      eval "name=\$name_$i"
      verdict=bad row=$(printf '%s\tbad\t-\t0\t-\t%s' "$name" "$problem")
      echo "$name: FAILED ($problem; $LOGS/$name.log)"
    fi
    case $verdict in ok) ok=$((ok + 1));; skip) skip=$((skip + 1));; *) bad=$((bad + 1));; esac
    printf '%s\n' "$row" >> "$LOGS/results.tsv"
    i=$((i + 1))
  done
}
# start I: run suite I, in a shell of its own; with more than one job in the background, once it has a slot (a line in
# the fifo on descriptor 3). The slot comes back also when that shell is killed
start() {
  if [ "$jobs" = 1 ]; then (run_one "$1"); show; return; fi
  read -r _ <&3
  show
  { (run_one "$1"); echo >&3; } &
  eval "pid_$1=\$!"
}
# run_all: the suites in $first, the others in the listed order, then (when all have ended) the --last ones, then the
# --alone ones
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
    eval "p=\${pid_$i:-}"; [ -n "$p" ] && wait "$p"; show
    i=$((i + 1))
  done
  wait
  cat "$T"/env/*/fallback.log > "$T/fallback.log" 2>/dev/null
  for w in last alone; do
    i=1; while [ "$i" -le "$total" ]; do
      eval "[ \"\$when_$i\" = $w ]" && { (run_one "$i"); show; }
      i=$((i + 1))
    done
  done
  tally
  if [ "$jobs" -gt 1 ]; then exec 3>&-; fi
}
# print_list: the suites and their commands, for --list
print_list() {
  i=1; while [ "$i" -le "$total" ]; do
    eval "printf '%s\\t%s\\n' \"\$name_$i\" \"\$cmd_$i\""
    i=$((i + 1))
  done
}
[ "$full" = 0 ] || . ./t/full/judge.sh
[ "${2:-}" != --selftest ] || LOGS=$T/logs # (a run's own logs may be in CHECK_LOGS)
[ "${2:-}" != --selftest ] || mkdir "$LOGS" || exit 2
if [ "${2:-}" = --selftest ] && [ "$full" = 1 ]; then full_selftest; exit; fi
if [ "${2:-}" = --selftest ]; then
  suite_timeout=1
  suite pass sh -c 'echo ok fixture'
  suite assertion sh -c 'printf "ok fixture\nBAD\tfixture\n"'
  suite status sh -c 'echo ok fixture; exit 3'
  suite empty sh -c ':'
  suite --last crash sh -c 'exit 2'
  suite timedout sh -c 'sleep 3'
  suite skipped sh -c "echo 'skip it'\\''s a fixture'"
  # the runner's own failures: the shell that runs a suite killed; results lost, cut short, doubled after the fact
  suite killed sh -c 'echo ok before; while [ ! -s "$1" ]; do sleep 0.1; done; read -r p < "$1"
    read -r _ _ _ p _ < "/proc/$p/stat"; kill -9 "$p"' sh "$T/kid/8"
  suite lost sh -c 'echo ok fixture'
  suite cut sh -c 'echo ok fixture'
  suite twice sh -c 'echo ok fixture'
  suite --last tamper sh -c 'cd "$1" && rm -f 9 && head -n 1 10 > cut && cat cut > 10 && cat 11 > two && cat two >> 11 &&
    echo ok tampered' sh "$T/res"
  run_all > "$T/out" 2>&1; cat "$T/out"
  [ "$ok/$bad/$skip/$total" = 2/9/1/12 ] || { echo "BAD check selftest counts: $ok/$bad/$skip/$total"; exit 1; }
  # (the suite after a killed one waits for its line until the end)
  [ "$out" = " pass assertion status empty crash timedout skipped" ] || { echo "BAD check selftest order:$out"; exit 1; }
  for w in 'killed: FAILED (no result' 'lost: FAILED (no result' 'cut: FAILED (a truncated' 'twice: FAILED (more than'; do
    grep -Fq "$w" "$T/out" || { echo "BAD check selftest: no line $w"; exit 1; }
  done
  echo "ok check selftest (pass, assertion, status, empty, crash, timeout, skip, order; $jobs at once)"
  echo "ok check selftest: killed, lost, truncated and doubled results fail the run"
  exit 0
fi
# checks: the default suites, on the binary $D
checks() {
  # BusyBox timeout orphans a watchdog on every call. With no reaping init, use the suite timeout
  # alone for the large tables. Standalone runs keep their per-case guards.
  batch=
  case $(timeout --help 2>&1) in *BusyBox*) batch=--suite-timeout;; esac
  suite cliberrno sh "$P"/t/cliberrno.sh "$D"  # errno left behind by a C library call that did not fail (Bionic)
  suite failalloc sh "$P"/t/failalloc.sh "$D"  # a launch without memory is refused: policy, trust level and limits are never lost
  suite launch sh "$P"/t/launch.sh "$D"  # how a launch and an exec can end: signals, limits, failed calls (t/launch.c)
  suite become sh "$P"/t/become.sh "$D" $batch  # a utility that starts commands stays: xargs, find, time with env, nice, nohup, stdbuf
  suite wctab sh "$P"/t/wctab.sh "$D"  # character classes and case outside ASCII: core/wctab.c and the binary
  suite entrymatrix sh "$P"/t/entrymatrix.sh "$D"
  suite utility-options sh "$P"/t/utility-options.sh "$D"
  suite dsh sh "$P"/t/dsh/run.sh "$D" $batch
  suite zsh-scripts sh "$P"/t/zsh/scripts.sh "$D"
  # the experimental python frontend (spec/20-python.md), in both builds; no CPython needed
  suite python sh "$P"/t/python/run.sh "$D"
  suite python-syntax sh "$P"/t/python/syntax.sh "$D"  # the accept/reject matrix against CPython's recorded verdicts
  suite untrusted sh "$P"/t/dsh/untrusted.sh "$D"
  suite untrusted-flag sh "$P"/t/dsh/untrusted-flag.sh "$D"
  suite hookdemand sh "$P"/t/hookdemand.sh "$D"  # signals reach Lua busy loops (the VM poll, core/vp_hook.c)
  suite loopfast sh "$P"/t/loopfast.sh "$D"  # the loop runners and command short cuts keep loop semantics
  suite bashfast sh "$P"/t/bashfast.sh "$D"  # the bash command and arithmetic short cuts keep bash semantics
  suite scaling sh "$P"/t/scaling.sh "$D"  # parsers and containers whose time once grew with the square of the input
  # bash behind every utility that starts a command is ours, under a policy and untrusted
  suite policy-wrappers sh "$P"/t/policy-wrappers.sh "$D" $batch
  suite policy-writers sh "$P"/t/policy-writers.sh "$D" $batch  # every utility against a policy that denies all writes
  suite expandfast sh "$P"/t/expandfast.sh "$D"  # expansions with constant parts made once keep sh and bash semantics
  suite values sh "$P"/t/dsh/values.sh "$D"
  B=$T/${prefix}bash-bin/bash
  mkdir -p "${B%/*}" && ln -s "$D" "$B" || exit 2
  suite bash-loop sh "$P"/t/bash/loop.sh "$B"  # a CHLD-trap and jobs case 24 times: no crash, no lost trap
  suite bash-hostile sh "$P"/t/bash/hostile.sh "$B"  # keys and operands from data: nothing runs, nothing else is written
  suite bash-trim sh "$P"/t/bash-trim.sh "$B"
  suite bash-wait-trap sh "$P"/t/bash-wait-trap.sh "$B"
  suite crash sh "$P"/t/crash.sh "$D"  # the crash report (core/vp_crash.c); its crash cases need DSH_TESTAPPLETS=1
  suite membudget sh "$P"/t/membudget.sh "$D" $batch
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
}
checks
suite shape sh "$P"/t/shape.sh  # the code-shape gate (CODE-SHAPE.md); needs no binary
suite shape-test sh "$P"/t/shape-test.sh  # the gate's own tests, under each awk installed (BusyBox's on Alpine)
# the host-fallback gate: its test, and the other suites' logs joined
suite --last fallback sh "$P"/t/fallback.sh "$D" "$T/fallback.log"
if [ "$full" = 1 ]; then . ./t/full/list.sh; fi
for n in $(printf %s "$only" | tr , ' '); do
  case $names in *" $n "*) ;; *) echo "check: --only: no suite $n" >&2; exit 2;; esac
done
if [ "$list" = 1 ]; then print_list; exit 0; fi
if [ "$full" = 1 ] && [ -z "$only" ]; then
  echo "check: the complete gate in $P, $total suites, $jobs at once"
  floors || exit 2
  for o in '' --full; do
    sh t/check.sh $o -j 8 "$D" --selftest > "$T/selftest.out" 2>&1 ||
      { cat "$T/selftest.out"; echo "check: the gate's own test failed"; exit 2; }
  done
fi
run_all
printf 'check: %d suites, ok=%d bad=%d skip=%d\n' "$total" "$ok" "$bad" "$skip"
[ "$bad" = 0 ] && [ $((ok + skip)) = "$total" ] && [ "$total" -gt 0 ]
