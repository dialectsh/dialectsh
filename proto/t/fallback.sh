#!/bin/sh
# SPDX-License-Identifier: MIT
# The host-fallback gate (CODE-SHAPE.md, "Wiring"; docs/ENVIRONMENT.md, DSH_NOFALLBACK). A built-in utility hands a
# call it does not support (an option it lacks) to the host's program of that name; under DSH_NOFALLBACK=1 that
# hand-over is refused, naming the command and the option, unless t/fallback.allow lists it. t/check.sh,
# t/regress.sh and t/bash/run.sh run under the gate.
#   sh t/fallback.sh BINARY [LOG]   the allowlist's form, the gate's own test, and LOG as --log does (t/check.sh)
#   sh t/fallback.sh --log LOG      fail on a refused hand-over in LOG (DSH_FALLBACK_LOG of a run): a test may have
#                                   swallowed the message, or failed the same way for another reason
#   sh t/fallback.sh --against REF  fail when t/fallback.allow at HEAD or in the work tree lists an entry that the
#                                   allowlist at REF does not (it only shrinks; CI passes the base commit)
#   sh t/fallback.sh --unused LOG   print the entries no hand-over in LOG used (candidates to drop)
set -u
here=${0%/*}; [ "$here" = "$0" ] && here=.
P=$(cd "$here/.." && pwd -P) || exit 2
ALLOW=$P/t/fallback.allow
bad=0
# an entry: NAME PATTERN # reason (follow-up); the pattern is a glob on the word ours refuses, or on a reason the
# runtime names: (call) for a call refused as a whole, collation
entries() {
  sed -n 's/^[[:space:]]*\([^#[:space:]][^[:space:]]*\)[[:space:]][[:space:]]*\([^[:space:]]*\).*/\1 \2/p' "$1"
}
# the refusals in a log, each once with its count
refused() {
  if [ ! -f "$1" ] || [ ! -r "$1" ]; then
    echo "FAIL log: $1 is missing or unreadable: the suite creates it before the run, so the gate could not write it"
    return 1
  fi
  grep -q '^refused' "$1" || return 0
  grep '^refused' "$1" | cut -f2- | sort | uniq -c | while read -r c line; do
    echo "FAIL refused ($c times): $line"
  done
  echo "  each is a call a built-in utility lacks, handed to the host's program: implement it, make it a clear"
  echo "  error, or (a real gap with a follow-up) list it in t/fallback.allow"
  return 1
}

case ${1:-} in
--log)
  [ $# = 2 ] || { echo "usage: sh t/fallback.sh --log LOG" >&2; exit 2; }
  refused "$2" || exit 1
  k=$(grep -c '^taken' "$2" 2>/dev/null); echo "ok fallback: no hand-over refused (${k:-0} listed ones taken)"
  exit 0;;
--against)
  [ $# = 2 ] || { echo "usage: sh t/fallback.sh --against REF" >&2; exit 2; }
  cd "$P/.." || exit 2
  git rev-parse --verify --quiet "$2^{commit}" > /dev/null || { echo "fallback: --against $2: no such commit" >&2; exit 2; }
  T=$(mktemp -d) || exit 2; trap 'rm -rf "$T"' 0
  if ! git show "$2:proto/t/fallback.allow" > "$T/ref" 2>/dev/null; then
    echo "ok against: no allowlist at $2, nothing to compare"; exit 0
  fi
  entries "$T/ref" | sort -u > "$T/r"
  for which in HEAD work; do
    if [ $which = HEAD ]; then git show HEAD:proto/t/fallback.allow > "$T/cur" 2>/dev/null || : > "$T/cur"
    else cp "$ALLOW" "$T/cur" || exit 2; fi
    entries "$T/cur" | sort -u > "$T/c"
    new=$(comm -13 "$T/r" "$T/c")
    [ -n "$new" ] || continue
    printf '%s\n' "$new" | while read -r n g; do
      echo "FAIL against: fallback.allow ($which) adds '$n $g', which the allowlist at $2 does not list:" \
        "implement it in the built-in, or make it a clear error"
    done
    bad=1
  done
  [ $bad = 0 ] && echo "ok against: fallback.allow lists nothing that $2's does not"
  exit $bad;;
--unused)
  [ $# = 2 ] || { echo "usage: sh t/fallback.sh --unused LOG" >&2; exit 2; }
  entries "$ALLOW" | while read -r n g; do
    awk -F '\t' -v n="$n" -v g="$g" '
      BEGIN { gsub(/[][().+^$|\\]/, "\\\\&", g); gsub(/\*/, ".*", g); gsub(/\?/, ".", g); r = "^" g "$" }
      $1 == "taken" && $2 == n && $3 ~ r { f = 1 } END { exit !f }' "$2" || echo "unused: $n $g"
  done
  exit 0;;
esac

D=${1:?usage: sh t/fallback.sh BINARY [LOG]}
LOG=${2:-}
case $D in /*) ;; *) D=$PWD/$D;; esac

# the allowlist: every entry gives its reason, none twice
if [ ! -f "$ALLOW" ]; then echo "FAIL allow-form: $ALLOW missing"; bad=1
else
  n=$(grep -c '^[[:space:]]*[^#[:space:]]' "$ALLOW")
  noreason=$(grep '^[[:space:]]*[^#[:space:]]' "$ALLOW" |
    grep -v '^[[:space:]]*[^[:space:]]*[[:space:]][[:space:]]*[^[:space:]]*[[:space:]][[:space:]]*#[[:space:]]*[^[:space:]]')
  dup=$(entries "$ALLOW" | sort | uniq -d)
  if [ -n "$noreason" ]; then echo "FAIL allow-form: entries without NAME PATTERN # reason: $noreason"; bad=1
  elif [ -n "$dup" ]; then echo "FAIL allow-form: listed twice: $dup"; bad=1
  else echo "ok allow-form ($n entries)"; fi
fi

# the gate itself: ours (a link to the binary) first on PATH, a stand-in for the host's program after it. Without the
# gate the call ours lacks goes to the stand-in; under it the call is refused (status 2, the option named); listed,
# it goes there again; and the log records each
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' 0
mkdir "$T/ours" "$T/host" || exit 2
for u in cal sort; do
  ln -s "$D" "$T/ours/$u" && printf '#!/bin/sh\necho host %s "$@"\n' $u > "$T/host/$u" && chmod +x "$T/host/$u" || exit 2
done
: > "$T/empty"
printf 'cal (call) # the gate test\n' > "$T/allow"
run() { PATH=$T/ours:$T/host:/usr/bin:/bin DSH_FALLBACK_LOG=$T/log "$@" 2>&1; echo "/$?"; }
want="host cal -w3 x
/0"
got=$(unset DSH_NOFALLBACK DSH_FALLBACK_ALLOW; run "$D" -c 'cal -w3 x')
if [ "$got" = "$want" ]; then echo "ok gate-off"; else echo "FAIL gate-off: want '$want' got '$got'"; bad=1; fi
got=$(DSH_NOFALLBACK=1 DSH_FALLBACK_ALLOW=$T/empty run "$D" -c 'cal -w3 x')
case $got in
  *"host cal"*) echo "FAIL gate-on: the host's ran: $got"; bad=1;;
  *"cal: util-linux cal can do this call, the built-in cal cannot"*/2) echo "ok gate-on";;
  *) echo "FAIL gate-on: want the refusal, status 2; got '$got'"; bad=1;;
esac
got=$(DSH_NOFALLBACK=1 DSH_FALLBACK_ALLOW=$T/allow run "$D" -c 'cal -w3 x')
if [ "$got" = "$want" ]; then echo "ok gate-allowed"; else echo "FAIL gate-allowed: want '$want' got '$got'"; bad=1; fi
got=$(DSH_NOFALLBACK=1 DSH_FALLBACK_ALLOW=$T/empty run "$D" -c 'sort -S 1M /dev/null')
case $got in
  *"sort: -S: GNU sort has this option, the built-in sort does not; without it: the same order, but sort chooses the memory it takes"*/2) echo "ok gate-names-option";;
  *) echo "FAIL gate-names-option: got '$got'"; bad=1;;
esac
lw=$(cut -f1-3 "$T/log" | tr '\t' ' ' | tr '\n' ',')
if [ "$lw" = "taken cal (call),refused cal (call),taken cal (call),refused sort -S," ]; then echo "ok gate-log"
else echo "FAIL gate-log: got '$lw'"; bad=1; fi

# the suites' log: a refusal a test did not report is still one
if [ -n "$LOG" ]; then
  if refused "$LOG"; then k=$(grep -c '^taken' "$LOG" 2>/dev/null); echo "ok suites: no hand-over refused (${k:-0} listed ones taken)"
  else bad=1; fi
fi
exit $bad
