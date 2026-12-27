# SPDX-License-Identifier: MIT

# t and ck compare both streams with the file name shortened and lines joined by spaces.
check_output() {
  got=$(printf %s "$got" | sed -e '/^  [ 0-9]* | /d' -e "s,[^ ]*s\.dsh:,s:,g" | tr '\n\t' '  ' | sed 's, */\([0-9]*\) *$,/\1,')
  want=$(printf %s "$tw")
  if [ "$got" = "$want" ]; then
    echo "ok $tn"
  else
    echo "BAD $tn: want '$want' got '$got'"
    bad=1
  fi
}

case_timeout="timeout 15"
[ "${2:-}" != --suite-timeout ] || case_timeout=
# t NAME WANT: the script comes on stdin; WANT is output (both streams, file name cut, lines joined by spaces)/status.
# Call traces (spec/10 "Call traces") are left out (DSH_NOTRACE); tt NAME WANT keeps them
# (dsh runs in a subshell whose own stderr is /dev/null: dash reports a child killed by a signal, "Terminated", on
# its stderr, which would otherwise be the captured stream)
NT=1
tt() { NT=; t "$@"; NT=1; }
t() {
  tn=$1 tw=$2
  shift 2
  cat > s.dsh
  got=$( {
    (DSH_NOTRACE=$NT; export DSH_NOTRACE; exec $case_timeout "$D" s.dsh "$@" </dev/null 2>&1)
    echo "/$?"
  } 2>/dev/null)
  check_output
}

# tb NAME WANT: t, then t again untrusted (level 2), the same WANT
tb() {
  tbn=$1 tbw=$2
  shift 2
  cat > tb.dsh
  t "$tbn" "$tbw" "$@" < tb.dsh
  tbd=$D
  D=$T/d2
  t "$tbn/2" "$tbw" "$@" < tb.dsh
  D=$tbd
}

# zt ZONE NAME WANT [ARGS]: t in the named zone, skipped where the system has no zone database for it (a C library falls
# back to UTC: Alpine and slim images come without tzdata)
zt() {
  tz=$1
  shift
  if [ -f "/usr/share/zoneinfo/$tz" ]; then
    TZ=$tz t "$@"
  else
    cat > /dev/null
    echo "skip $1 (no /usr/share/zoneinfo/$tz: install tzdata)"
  fi
}

# ck NAME WANT [OPTIONS]: dialectsh --check on the script from stdin; WANT as for t (the report is on stdout)
ck() {
  tn=$1 tw=$2
  shift 2
  cat > s.dsh
  got=$($case_timeout "$D" "$@" --check s.dsh </dev/null 2>&1; echo "/$?")
  check_output
}

# lines: the generated Lua never has more lines than the source (and the compiler succeeded with some)
lines() {
  cat > s.dsh
  n=$(wc -l < s.dsh)
  $case_timeout "$D" --dialect dsh --dump "$(cat s.dsh)" </dev/null > s.lua
  st=$?
  m=$(wc -l < s.lua)
  if [ $st = 0 ] && [ -s s.lua ] && [ "$m" -le $((n + 1)) ]; then
    echo "ok lines $1"
  else
    echo "BAD lines $1: $n source, $m generated"
    bad=1
  fi
}
