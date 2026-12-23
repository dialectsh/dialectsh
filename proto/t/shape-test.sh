#!/bin/sh
# SPDX-License-Identifier: MIT
# shape-test.sh: tests of the code-shape gate (proto/t/shape.sh) on small scratch trees, once under every awk found:
# gawk, mawk, nawk, BusyBox's (busybox awk) and the system's awk. Usage: sh proto/t/shape-test.sh [-v]
# Each awk that runs prints "ok AWK: N cases"; a failed case prints FAIL with the gate's output. Exit status 1 when
# a case fails, 2 when no awk is found. Needs git for the cases about git work trees (they are skipped without it).
set -u
LC_ALL=C
export LC_ALL
here=$(cd "${0%/*}" && pwd -P) || exit 2
GATE=$here/shape.sh
verbose=0
[ "${1-}" = -v ] && verbose=1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/shape-test.XXXXXX") || exit 2
trap 'chmod -R u+rwx "$tmp" 2> /dev/null; rm -rf "$tmp"' 0
trap 'exit 130' INT
trap 'exit 143' TERM
HAVE_GIT=0
command -v git > /dev/null 2>&1 && HAVE_GIT=1
# text that must not appear literally here: the publication check would flag this file
SPEC=spec
# The assistant names and addresses are put together here, so that the release scrubber
# (tools/release/check-export.py) finds none in this file
AT=@ CL=Cl''aude CO=Co-auth''ored-by
SESS=$CL-Session

# the awks, each as an "awk" command of its own directory
n_awk=0
for a in gawk mawk nawk busybox awk; do
  p=$(command -v $a 2> /dev/null) || continue
  case $a in
    busybox) "$p" awk 'BEGIN { exit 0 }' 2> /dev/null || continue
      run="exec '$p' awk \"\$@\"";;
    *) run="exec '$p' \"\$@\"";;
  esac
  mkdir -p "$tmp/awk-$a"
  printf '#!/bin/sh\n%s\n' "$run" > "$tmp/awk-$a/awk"
  chmod +x "$tmp/awk-$a/awk"
  AWKS="${AWKS-} $a"
  n_awk=$((n_awk + 1))
done
[ $n_awk -gt 0 ] || { echo "shape-test: no awk found" >&2; exit 2; }

# lines N TEXT: N lines of TEXT
# (not yes | head: with SIGPIPE ignored, BusyBox's yes never ends)
lines() { awk 'BEGIN { for (i = ARGV[1]; i > 0; i--) print ARGV[2] }' "$1" "$2"; }
# put PATH N [TEXT]: a file with an SPDX line and N lines in all
put() {
  mkdir -p "$(dirname "$T/$1")"
  case $1 in *.c|*.h) c='// SPDX-License-Identifier: MIT';; *) c='# SPDX-License-Identifier: MIT';; esac
  case $1 in *.lua) c='-- SPDX-License-Identifier: MIT';; esac
  { echo "$c"; [ "$2" -le 1 ] || lines $(($2 - 1)) "${3:-x = 1}"; } > "$T/$1"
}
# fresh [git]: a new tree with the gate, an empty generated list and a clean file in each directory
fresh() {
  T=$tmp/tree.$cases
  rm -rf "$T"
  mkdir -p "$T/proto/t" "$T/proto/core" "$T/proto/lib"
  cp "$GATE" "$T/proto/t/shape.sh"
  printf '# SPDX-License-Identifier: MIT\n# generated files\n' > "$T/proto/t/shape.generated"
  put proto/core/ok.c 92 'int x;'
  put proto/lib/ok.lua 10
  if [ "${1-}" = git ]; then
    git init -q "$T" && git -C "$T" config user.email "t${AT}example.invalid" && git -C "$T" config user.name t &&
      git -C "$T" config commit.gpgsign false
  fi
}
commit() { git -C "$T" add -A && git -C "$T" commit -q -m "${1:-c}" ${2+"$2"}; }
gate() { (cd "$T" && sh proto/t/shape.sh "$@") > "$tmp/out" 2>&1; rc=$?; }
# expect RC [PATTERN]: the last gate's status, and a line of its output matching PATTERN (grep -E)
expect() {
  cases=$((cases + 1))
  ok=1
  [ "$rc" = "$1" ] || ok=0
  if [ $# -ge 2 ] && ! grep -Eq -- "$2" "$tmp/out"; then ok=0; fi
  if [ $ok = 1 ]; then
    [ $verbose = 0 ] || echo "  ok $cur: $what"
  else
    failed=$((failed + 1))
    echo "FAIL $cur: $what: status $rc, wanted $1${2+, output matching $2}"
    sed 's/^/    /' "$tmp/out" | head -20
  fi
}
no() { # no PATTERN: the last gate's output has no line matching PATTERN
  cases=$((cases + 1))
  if grep -Eq -- "$1" "$tmp/out"; then failed=$((failed + 1)); echo "FAIL $cur: $what: output matches $1"
    sed 's/^/    /' "$tmp/out" | head -20; fi
}
base() { { echo '# format 2'; [ $# = 0 ] || printf '%s\n' "$@"; } > "$T/proto/t/shape.baseline"; }

scenarios() {
  # --- numbers: fields compared as numbers under every awk ---------------------------------------------------
  what="a 92-line file passes (\"92\" is more than \"1500\" as text)"; fresh; base; gate; expect 0 'ok shape: 3 files'
  what="1501 lines fail at line 1501"; put proto/lib/big.lua 1501; gate; expect 1 'big.lua:1501: lines 1501, limit 1500\. Split'
  no '\(baseline'
  what="a baselined 1600-line file may reach 1632"; base 'proto/lib/big.lua 1600 0 9 0'; put proto/lib/big.lua 1632
  gate; expect 0
  what="1633 lines break the 2% slack"; put proto/lib/big.lua 1633; gate
  expect 1 'big.lua:1633: lines 1633, limit 1632 \(baseline 1600 \+ 32 slack\)'
  what="the slack is at most 40 lines"; rm "$T/proto/lib/big.lua"; base 'proto/t/big.sh 3100 0 9 0'; put proto/t/big.sh 3140; gate; expect 0
  put proto/t/big.sh 3141; gate; expect 1 'limit 3140 \(baseline 3100 \+ 40 slack\)'
  what="wide: 10 under a baseline of 9 (+2)"; fresh; put proto/lib/w.lua 100
  lines 10 "$(lines 170 x | tr -d '\n')" >> "$T/proto/lib/w.lua"; base 'proto/lib/w.lua 110 9 170 0'; gate; expect 0
  what="wide: 100 under a baseline of 99"; put proto/lib/w.lua 9000; lines 100 "$(lines 170 x | tr -d '\n')" >> "$T/proto/lib/w.lua"
  base 'proto/lib/w.lua 9100 99 170 0'; gate; expect 0
  what="wide: 102 over a baseline of 99 + 2"; lines 2 "$(lines 170 x | tr -d '\n')" >> "$T/proto/lib/w.lua"; gate
  expect 1 'w.lua:9001: lines over 160 characters 102, limit 101 \(baseline 99 \+ 2\)'
  what="--update lowers 10000 to 9999"; fresh; put proto/lib/big.lua 9999; base 'proto/lib/big.lua 10000 0 9 0'
  gate --update; expect 0 'update: proto/lib/big.lua 10000 0 9 0 0 0 0 -> 9999 0 9 0 0 0 0'
  grep -q '^proto/lib/big.lua 9999 0 9 0$' "$T/proto/t/shape.baseline" || { rc=x; }; expect 0
  # --- the baseline itself --------------------------------------------------------------------------------
  fresh; put proto/lib/big.lua 2000
  what="a number with a suffix is refused"; base 'proto/lib/big.lua 10000x 0 9 0'; gate; expect 2 'not a decimal number'
  what="a path twice is refused"; base 'proto/lib/big.lua 2000 0 9 0' 'proto/lib/big.lua 2000 0 9 0'; gate
  expect 2 'has two rows'
  what="5 numbers are refused"; base 'proto/lib/big.lua 2000 0 9 0 0'; gate; expect 2 'not a baseline row'
  what="a tab between fields is refused"; base "$(printf 'proto/lib/big.lua\t2000 0 9 0')"; gate; expect 2 'not a baseline row'
  what="a blank line is refused"; base 'proto/lib/big.lua 2000 0 9 0' ''; gate; expect 2 'not a baseline row'
  what="the SPDX number is 0 or 1"; base 'proto/lib/big.lua 2000 0 9 0 0 0 2'; gate; expect 2 '0 or 1'
  what="a missing baseline is an error"; rm "$T/proto/t/shape.baseline"; gate; expect 2 'missing.*--init'
  what="--init writes a missing one"; gate --init; expect 0 'init: 1 files'
  grep -q '^proto/lib/big.lua 2000 0 31 0$' "$T/proto/t/shape.baseline" || rc=x; expect 0
  what="--init refuses an existing one"; gate --init; expect 2 'exists'
  what="--update writes nothing when the check fails"; put proto/lib/new.lua 1600; cp "$T/proto/t/shape.baseline" "$tmp/b0"
  put proto/lib/big.lua 1990; gate --update; expect 1 'baseline is unchanged'
  cmp -s "$tmp/b0" "$T/proto/t/shape.baseline" || rc=x; expect 1
  what="--update leaves no temporary file"; rm "$T/proto/lib/new.lua"; gate --update; expect 0
  [ -z "$(ls "$T/proto/t" | grep -v '^shape\.\(sh\|baseline\|generated\)$')" ] || rc=x; expect 0
  # --- messages ------------------------------------------------------------------------------------------
  what="a grown file within its slack passes"; fresh; put proto/lib/big.lua 1600; base 'proto/lib/big.lua 1600 1 9 0'
  printf '%s\n' "$(lines 170 x | tr -d '\n')" >> "$T/proto/lib/big.lua"; gate; expect 0; no 'note:'
  what="no --update note when only a number under its plain limit dropped"; put proto/lib/big.lua 1600; gate; expect 0
  no 'note:'
  what="an --update note when the lines went down"; put proto/lib/big.lua 1590; gate; expect 0 'note: 1 baselined'
  # --- generated files -----------------------------------------------------------------------------------
  what="a listed file whose header names its generator is skipped"; fresh; base
  { echo '-- made by tools/gen.sh; do not edit'; lines 2000 'x = 1'; } > "$T/proto/lib/data.lua"
  echo 'proto/lib/data.lua tools/gen.sh' >> "$T/proto/t/shape.generated"; gate --verbose
  expect 0 'skip proto/lib/data.lua: generated \(tools/gen.sh\)'
  what="a listed file whose header does not name it fails"; echo 'proto/lib/data.lua tools/other.sh' >> "$T/proto/t/shape.generated"
  gate; expect 2 'twice'
  printf '# SPDX-License-Identifier: MIT\nproto/lib/data.lua tools/other.sh\n' > "$T/proto/t/shape.generated"; gate
  expect 1 'data.lua:1: listed in proto/t/shape.generated'
  what="\"generated from\" in a header does not skip a file"; fresh; base
  { echo '-- SPDX-License-Identifier: MIT'; echo '-- the data is generated from real nu'; lines 1600 'x = 1'; } > "$T/proto/lib/sigs.lua"
  gate; expect 1 'sigs.lua:1501: lines'
  what="a listed file that is not there is an error"; rm "$T/proto/lib/sigs.lua"
  echo 'proto/lib/gone.lua tools/gen.sh' >> "$T/proto/t/shape.generated"; gate; expect 2 'not a checked file'
  # --- the C scanner -------------------------------------------------------------------------------------
  fresh; base
  what="a string continued over lines is not a statement"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do printf 'const char *s%d = "a\\\n;;;";\n' $i; done; } > "$T/proto/core/s.c"
  gate; expect 0
  what="a block comment over lines is not a statement"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do printf '/* one\n a; b; c;\n*/ int v%d;\n' $i; done; } > "$T/proto/core/s.c"
  gate; expect 0
  what="a // comment continued by a backslash is not a statement"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do printf '// note \\\n a; b; c;\nint v%d;\n' $i; done; } > "$T/proto/core/s.c"
  gate; expect 0
  what="a for header is one statement"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do echo '  for (i = 0; i < n; i++) x++;'; done; } > "$T/proto/core/s.c"
  gate; expect 0
  what="a macro body is not a one-line function"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do printf '#define F%d(x) \\\nint f%d(void) { return x; }\n' $i $i; done; } > "$T/proto/core/s.c"
  gate; expect 0
  what="three statements on a line are dense"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do echo '  a = 1; b = 2; return a + b;'; done; } > "$T/proto/core/s.c"
  gate; expect 1 's.c:2: dense lines .* 3, limit 2'
  what="a function on one line is dense"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do echo "int f$i(int a) { return a; }"; done; } > "$T/proto/core/s.c"
  gate; expect 1 's.c:2: dense lines .* 3, limit 2'
  what="a statement after a string that ends on its line counts"
  { echo '// SPDX-License-Identifier: MIT'; for i in 1 2 3; do echo '  s = "a;b"; t = 1; u = 2;'; done; } > "$T/proto/core/s.c"
  gate; expect 1 'dense lines'
  # --- hygiene -------------------------------------------------------------------------------------------
  what="trailing space in a .lua file"; fresh; base; echo 'x = 1 ' >> "$T/proto/lib/ok.lua"; gate
  expect 1 'ok.lua:11: lines ending in a space or tab 1, limit 0'
  what="trailing space in a .sh file is not checked"; fresh; base; put proto/t/a.sh 3; echo 'x=1 ' >> "$T/proto/t/a.sh"; gate
  expect 0
  what="a tab-indented C line"; fresh; base; printf '\tint y;\n' >> "$T/proto/core/ok.c"; gate
  expect 1 'ok.c:93: lines indented with a tab 1, limit 0'
  what="no SPDX line in the first 5 lines"; fresh; base; { lines 5 '# x'; echo '# SPDX-License-Identifier: MIT'; } > "$T/proto/t/a.sh"
  gate; expect 1 'a.sh:1: SPDX-License-Identifier lines missing'
  what="a baselined missing SPDX line"; base 'proto/t/a.sh 6 0 33 0 0 0 1'; gate; expect 0
  # --- file names ----------------------------------------------------------------------------------------
  what="a name with a space"; fresh; base; put "proto/lib/my file.lua" 1600; gate; expect 1 'my file.lua:1501: lines 1600'
  what="a non-ASCII name"; fresh; base; put "proto/lib/$(printf '\303\251').lua" 3000; gate; expect 1 ':1501: lines 3000'
  what="a long non-ASCII line counts its bytes"; fresh; base; put proto/lib/u.lua 2
  for i in 1 2 3; do lines 81 "$(printf '\303\251')" | tr -d '\n'; echo; done >> "$T/proto/lib/u.lua"; gate
  expect 1 'u.lua:3: lines over 160 characters 3, limit 2'
  if [ "$(id -u)" != 0 ]; then
    what="an unreadable file is an error, not a deletion"; fresh; base; put proto/lib/secret.lua 3
    chmod 000 "$T/proto/lib/secret.lua"; gate; expect 2 'cannot read proto/lib/secret.lua'
    chmod 644 "$T/proto/lib/secret.lua"
  fi
  [ $HAVE_GIT = 1 ] || return 0
  what="a tab in a file name is refused"; fresh git; base; put "$(printf 'proto/lib/a\tb.lua')" 3; gate
  expect 2 'refusing the file name proto/lib/a\?b.lua'
  what="a newline in a file name is refused"; fresh git; base; put "$(printf 'proto/lib/a\nb.lua')" 3; gate
  expect 2 'refusing the file name'
  what="a tracked file deleted from the work tree is gone, not unreadable"; fresh git; base; put proto/lib/d.lua 3
  commit; rm "$T/proto/lib/d.lua"; gate; expect 0 'ok shape: 3 files'
  what="git refusing the work tree falls back to find, and says so"; mkdir -p "$tmp/fakegit"
  printf '#!/bin/sh\necho "fatal: detected dubious ownership in repository" >&2\nexit 128\n' > "$tmp/fakegit/git"
  chmod +x "$tmp/fakegit/git"
  (cd "$T" && PATH=$tmp/fakegit:$PATH sh proto/t/shape.sh) > "$tmp/out" 2>&1; rc=$?
  expect 0 'note: git cannot use this work tree \(detected dubious ownership'
  # --- --against -----------------------------------------------------------------------------------------
  what="--against: a lower number passes (9999 under 10000)"; fresh git; put proto/lib/big.lua 9999
  base 'proto/lib/big.lua 10000 9 300 0'; commit; base 'proto/lib/big.lua 9999 9 300 0'; gate --against HEAD
  expect 0 'ok against: the baseline \(worktree\)'
  what="--against: a raised number fails (10 over 9)"; base 'proto/lib/big.lua 10000 10 300 0'; gate --against HEAD
  expect 1 'raises proto/lib/big.lua'
  what="--against: a baseline deleted from the work tree fails"; rm "$T/proto/t/shape.baseline"; gate --against HEAD
  expect 2 'missing'
  what="--against: a baseline deleted at HEAD fails"; fresh git; base; commit; git -C "$T" rm -q proto/t/shape.baseline
  commit; base; gate --against HEAD~1; expect 1 'missing at HEAD'
  what="--against: no baseline at REF passes"; fresh git; commit; base; gate --against HEAD; expect 0 'no baseline at'
  what="--against: a format-1 REF lets in a row only for the newer rules"; fresh git; { echo '# old'; } > "$T/proto/t/shape.baseline"
  commit; { lines 6 '# x'; } > "$T/proto/t/a.sh"; base 'proto/t/a.sh 6 0 3 0 0 0 1'; gate --against HEAD; expect 0
  what="--against: a format-1 REF does not let in a row over a plain limit"; put proto/lib/big.lua 1600
  base 'proto/t/a.sh 6 0 3 0 0 0 1' 'proto/lib/big.lua 1600 0 9 0'; gate --against HEAD; expect 1 'adds proto/lib/big.lua'
  what="--against: a format-2 REF lets in no new row"; fresh git; base; commit; { lines 6 '# x'; } > "$T/proto/t/a.sh"
  base 'proto/t/a.sh 6 0 3 0 0 0 1'; gate --against HEAD; expect 1 'adds proto/t/a.sh'
  # --- --public ------------------------------------------------------------------------------------------
  what="--public: no --repo (another repository checks its own commits)"; fresh git; base
  mkdir -p "$T/tools/release"; printf 'include proto/*\n' > "$T/tools/release/MANIFEST"; commit
  gate --public HEAD --repo "$T"; expect 2 'usage'
  what="--public: a Copilot co-author in the trailer block fails"
  git -C "$T" commit -q --allow-empty -m 'x' -m 'body' -m "$CO: GitHub Copilot <c${AT}example.invalid>"
  gate --public HEAD~1..HEAD; expect 1 "FAIL trailer .*$CO: GitHub Copilot"
  what="--public: a session trailer fails"; git -C "$T" commit -q --allow-empty -m 'x' -m "$SESS: https://example.invalid/1"
  gate --public HEAD~1..HEAD; expect 1 "FAIL trailer .*$SESS"
  what="--public: a Generated-with line before the trailers fails"
  git -C "$T" commit -q --allow-empty -m 'x' -m "$(printf '\360\237\244\226 Generated with [%s Code](https://example.invalid)' "$CL")" -m "Signed-off-by: a <a${AT}example.invalid>"
  gate --public HEAD~1..HEAD; expect 1 'FAIL trailer .*Generated with'
  what="--public: a co-author line in the body, not the trailer block, passes"
  git -C "$T" commit -q --allow-empty -m 'x' -m "$CO: $CL <a${AT}example.invalid>" -m 'More text.'
  gate --public HEAD~1..HEAD; expect 0 'no assistant trailers in 1 commits'
  what="--public: a person whose name starts with an assistant's passes"
  git -C "$T" commit -q --allow-empty -m 'x' -m "$CO: ${CL}tte Example <c${AT}example.invalid>"
  gate --public HEAD~1..HEAD; expect 0 'no assistant trailers'
  what="--public: the files as committed, not as in the work tree"; fresh git; base
  mkdir -p "$T/tools/release"; printf 'include proto/*\n' > "$T/tools/release/MANIFEST"
  printf '# see %s/1\n' "$SPEC" >> "$T/proto/lib/ok.lua"; commit; put proto/lib/ok.lua 10
  gate --public --strict; expect 1 "private-ref proto/lib/ok.lua:11: $SPEC/1"
  what="--public --tree: a one-digit spec reference"; mkdir -p "$tmp/exp.$cases"; printf 'see %s/7 here\n' "$SPEC" > "$tmp/exp.$cases/a.md"
  gate --public --tree "$tmp/exp.$cases"; expect 0 "private-ref a.md:1: $SPEC/7"
  return 0
}

failed=0 total=0
for a in $AWKS; do
  cur=$a cases=0
  PATH=$tmp/awk-$a:$PATH
  export PATH
  scenarios
  PATH=${PATH#"$tmp/awk-$a:"}
  total=$((total + cases))
  echo "ran $a: $cases cases"
done
if [ $failed = 0 ]; then echo "ok shape-test: $total cases under$AWKS"; else echo "FAIL shape-test: $failed of $total cases"; exit 1; fi
