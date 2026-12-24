#!/bin/sh
# SPDX-License-Identifier: MIT
# Crash-test harness: builds dialectsh with sanitizers (build.sh DSH_SANITIZE, default address,undefined, into
# build-san/) and runs the core suites under it, so a memory error or undefined behaviour aborts loudly.
# Usage from proto/: t/sancheck.sh [suite...]; suites: check (t/check.sh), regress (t/regress.sh), bash (t/bash/run.sh);
# default all three (the public tree has only check). SAN=list picks the sanitizers, SAN_BUILD=0 reuses build-san/, SAN_REL=1 makes a release build.
# Every report is fatal (-fno-sanitize-recover=all) and is written to build-san/san-logs/run.N/ (log_path), so a
# report from a child process or a suite that hides stderr is still counted. Exit 1 on a report (SAN_STRICT=1: or a
# failed suite).
# Limits: ASan's shadow needs the address space, so ulimit -v is lifted (VLIMIT=unlimited) and each process is held
# to SAN_RSS_MB (default 2048) resident instead (hard_rss_limit_mb); ulimit -u 9000 stays. Leaks are not reported
# (a shell exits without freeing). Takes 3-5 times a normal run.
set -u
case $0 in */*) cd "${0%/*}/.." || exit 2;; esac
SAN=${SAN:-address,undefined}; B=build-san
if [ $# = 0 ]; then
  set -- check
  [ ! -f t/regress.sh ] || set -- "$@" regress
  [ ! -f t/bash/run.sh ] || set -- "$@" bash
fi
if [ "${SAN_BUILD:-1}" != 0 ]; then
  echo "sancheck: building $B/ with -fsanitize=$SAN (a minute or more)" >&2
  mkdir -p $B || exit 2
  DSH_SANITIZE=$SAN DSH_RELEASE=${SAN_REL:-0} V=-san ./build.sh > $B/build.log 2>&1 ||
    { tail -n 20 $B/build.log; echo "sancheck: build failed ($B/build.log)" >&2; exit 2; }
fi
X=$B/dsh; [ -x $X ] || X=$B/dialectsh; [ -x $X ] || { echo "sancheck: no $B/dsh or $B/dialectsh" >&2; exit 2; }
# the suites want build-san/dsh (check, regress) and build-san/bash, hard links to the binary
[ -x $B/dsh ] || ln -f $B/dialectsh $B/dsh || exit 2
ln -f $B/dialectsh $B/bash || exit 2
n=1; while [ -e $B/san-logs/run.$n ]; do n=$((n + 1)); done; L=$PWD/$B/san-logs/run.$n; mkdir -p "$L" || exit 2
case $SAN in *address*) VLIMIT=unlimited; export VLIMIT;; esac
ulimit -u 9000 2>/dev/null || ulimit -p 9000
# quarantine 32 MB, not 256: freed blocks wait there before reuse, and the shell's churn made 256 MB of it cost 2.3 GB
# resident (t/bash/cases/chld-locale-jobs.sh; 12 MB without ASan). Signals stay with dialectsh's own handler
# (core/vp_crash.c): the suites send SIGSEGV and SIGFPE on purpose and want its status and report
ASAN_OPTIONS="log_path=$L/asan:detect_leaks=0:hard_rss_limit_mb=${SAN_RSS_MB:-2048}:quarantine_size_mb=32"
ASAN_OPTIONS="$ASAN_OPTIONS:allocator_may_return_null=1:handle_segv=0:handle_sigbus=0:handle_sigfpe=0:handle_sigill=0"
UBSAN_OPTIONS="log_path=$L/ubsan:print_stacktrace=1:halt_on_error=1:suppressions=$PWD/t/ubsan.supp"
export ASAN_OPTIONS UBSAN_OPTIONS
CHECK_TIMEOUT=${CHECK_TIMEOUT:-1200}; export CHECK_TIMEOUT
fail=0
for s in "$@"; do
  echo "sancheck: $s" >&2
  case $s in
  check) env --default-signal=INT sh t/check.sh $B/dsh > "$L/check.out" 2>&1; st=$?; tail -n 1 "$L/check.out";;
  regress) sh t/regress.sh $B/dsh > "$L/regress.out" 2>&1; st=$?
    echo "regress: $(grep -c '^ok' "$L/regress.out") ok, $(grep -c '^BAD' "$L/regress.out") bad";;
  # -v: a failed case shows its diff, and so any report on its stderr (the cases run with a cleared environment)
  bash) V=-san WATCHDOG=${WATCHDOG:-180} env --default-signal=INT sh t/bash/run.sh -v > "$L/bash.out" 2>&1; st=$?
    tail -n 1 "$L/bash.out";;
  *) echo "sancheck: unknown suite $s (check, regress, bash)" >&2; exit 2;;
  esac
  [ $st = 0 ] || fail=1
done
# the reports: one file per reporting process, plus the ones a suite caught on stderr (a suite that clears the
# environment loses log_path). Not findings: ASan that cannot start under a test's own ulimit -v ("failed to
# allocate", "out of memory"), and a process stopped at SAN_RSS_MB (the tests that exhaust memory on purpose)
E='ERROR: AddressSanitizer: [^o]|ERROR: AddressSanitizer: o[^u]|runtime error:'
r=0 lim=0; for f in "$L"/asan.* "$L"/ubsan.*; do [ -s "$f" ] || continue
  if grep -q -E "$E" "$f"; then r=$((r + 1))
    echo "--- $f"; grep -m 1 -E 'ERROR: |runtime error:' "$f"; grep -m 4 -E '^ +#[0-9]+ ' "$f"
  else lim=$((lim + 1)); fi; done
for f in "$L"/*.out $B/check-logs/*.log; do [ -f "$f" ] || continue
  grep -q -E "$E" "$f" || continue; r=$((r + 1))
  echo "--- $f"; grep -m 3 -E "$E" "$f"; done
# a suite case fails under the sanitizers when it sets its own ulimit -v or a tight time limit (docs/hardening.md
# lists them): the status follows the reports, and a failed suite counts too only with SAN_STRICT=1
echo "sancheck: $r sanitizer reports, $lim limit stops (not findings), suites $( [ $fail = 0 ] && echo ok || echo FAILED) (logs: $L)"
[ $r = 0 ] && { [ $fail = 0 ] || [ "${SAN_STRICT:-0}" = 0 ]; }
