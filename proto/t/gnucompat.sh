#!/bin/sh
# SPDX-License-Identifier: MIT
# grep, sed, diff, cmp, diff3, sdiff and patch against Debian's GNU tools: t/gnucompat.sh [dialectsh] [NAME...].
# Each case in t/gnucompat.cases ("NAME COMMAND", one a line) runs in a fresh copy of a small fixture tree under
# LC_ALL=C and TZ=UTC with PATH holding only links to the binary (sh, grep, sed ...), host fallback refused. Its
# stdout, stderr and status must equal the case's entry in t/gnucompat.golden, recorded from the GNU tools of
# Debian 13 (grep 3.11, sed 4.9, diffutils 3.10, patch 2.8). A case may list a known difference after its golden
# ("== NAME known LABEL: why"); GNUCOMPAT_OUT=DIR keeps each case's record in DIR/NAME. The version and help texts differ by design and are not compared whole.
# t/gnucompat.sh --regen IMAGE rewrites the golden from the podman image IMAGE (localhost/appu-vtree-test:2).
# t/gnucompat.sh --raw OUT is the inner loop: it runs the cases with the tools on PATH and writes OUT/NAME.1 (stdout),
# NAME.2 (stderr) and NAME.s (status). Each case gets a fresh copy of the fixture beside the others; the run's directory goes at exit. MIT
set -u
H=$(cd "${0%/*}" && pwd)
C=$H/gnucompat.cases G=$H/gnucompat.golden

# the fixture: plain files with fixed times, a binary file, a small tree, files for diff and patch
fixture() {
  printf 'abc\nxyz\nfoo bar\nFoo\nfoo\n' > a
  printf 'one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\n' > n
  printf 'text foo\n\000binary\nfoo again\n' > bin
  printf 'a-b\na.b\na*b\nab\n(x)\n' > re
  printf 'foo\r\nbar\r\n' > crlf
  printf 'no newline foo' > nonl
  mkdir -p d/s d/t
  printf 'foo c\n' > d/x.c
  printf 'foo h\n' > d/s/y.h
  printf 'foo txt\n' > d/z.txt
  printf 'bar\n' > d/t/w.c
  printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\n' > o1
  printf 'l1\nl2\nL3\nl4\nl5\nl6\nl7\nl8\n' > o2
  printf 'l1\nx2\nl3\nl4\nl5\nl6\n' > o3
  printf 'same\n' > s1
  printf 'same\n' > s2
  printf 'a\tb\n  c d \n' > ws1
  printf 'a  b\n  c d\n' > ws2
  printf 'A\nb\n' > case1
  printf 'a\nB\n' > case2
  mkdir -p p1 p2
  printf 'one\n' > p1/f
  printf 'two\n' > p2/f
  printf 'only\n' > p1/g
  printf 'abc\0def\n' > nul1
  printf 'abc\0dxf\n' > nul2
  printf 's/foo/FOO/\n' > script.sed
  printf 'foo\nabc\n' > pats
  printf -- '--- o1\n+++ o1\n@@ -1,7 +1,8 @@\n l1\n l2\n-l3\n+L3\n l4\n l5\n l6\n l7\n+l8\n' > u.p
  printf -- '--- a/o1\n+++ b/o1\n@@ -2,3 +2,3 @@\n l2\n-l3\n+L3\n l4\n--- a/s1\n+++ b/s1\n@@ -1 +1 @@\n-same\n+SAME\n' > m.p
  printf -- '*** o1\n--- o1\n***************\n*** 1,4 ****\n  l1\n  l2\n! l3\n  l4\n--- 1,4 ----\n  l1\n  l2\n! L3\n  l4\n' > c.p
  printf '3c3\n< l3\n---\n> L3\n7a8\n> l8\n' > n.p
  printf '7a\nl8\n.\n3c\nL3\n.\n' > e.p
  printf -- '--- o1\n+++ o1\n@@ -2,3 +2,3 @@\n l2\n-zz\n+L3\n l4\n' > bad.p
  printf -- '--- o1\n+++ o1\n@@ -2,3 +2,3 @@\n l2\n-L3\n+l3\n l4\n' > rev.p
  printf -- '--- o1\n+++ o1\n@@ -4,3 +4,3 @@\n l2\n-l3\n+L3\n l4\n' > off.p
  printf -- '--- new\n+++ new\n@@ -0,0 +1,2 @@\n+n1\n+n2\n' > new.p
  printf -- '--- s1\n+++ /dev/null\n@@ -1 +0,0 @@\n-same\n' > del.p
  printf 'garbage\nmore\n' > junk.p
  touch -d '2020-01-02 03:04:05' a n bin re crlf nonl d/x.c d/s/y.h d/z.txt d/t/w.c o1 o2 o3 s1 s2 ws1 ws2 \
    case1 case2 p1/f p2/f p1/g nul1 nul2 script.sed pats
}

raw() {
  out=$1
  mkdir -p "$out/fix" && (cd "$out/fix" && fixture) || exit 2
  shift
  while IFS= read -r line; do
    case $line in '#'*|'') continue;; esac
    name=${line%% *} code=${line#* }
    if [ $# -gt 0 ]; then
      want=0
      for n; do [ "$n" = "$name" ] && want=1; done
      [ $want = 1 ] || continue
    fi
    # a fresh copy of the fixture for each case; nothing is deleted (the run's directory is left behind)
    cp -Rp "$out/fix" "$out/c.$name" && cd "$out/c.$name" || exit 2
    sh -c "$code" > "$out/$name.1" 2> "$out/$name.2" < /dev/null
    echo $? > "$out/$name.s"
    cd "$out" || exit 2
  done < "$C"
}

# encode DIR NAME: the case's record as the golden keeps it. A line git would flag (trailing blanks, a conflict
# marker) or that reads as the golden's own syntax is kept as |LINE|
encode() {
  for k in 1 2; do
    [ $k = 2 ] && echo "-- stderr"
    f=$1/$2.$k
    awk '/[ \t\r]$/ || /^(<<<<<<<|=======|>>>>>>>|[|]|== |-- stderr$|\\ no newline$|\/[0-9]+$)/ { $0 = "|" $0 "|" } 1' "$f"
    if [ -s "$f" ] && [ "$(tail -c 1 "$f" | wc -l)" -eq 0 ]; then printf '\\ no newline\n'; fi
  done
  echo "/$(cat "$1/$2.s")"
}

names() { grep -v '^#' "$C" | grep -v '^$' | sed 's/ .*//'; }

case ${1:-} in
--raw) shift; raw "$@"; exit;;
--regen)
  img=${2:?--regen needs a podman image}
  W=$(mktemp -d) || exit 2; trap 'rm -rf "$W"' EXIT
  podman run --rm --network none -v "$H:/t:ro,Z" -v "$W:/o:Z" -w /o -e LC_ALL=C -e TZ=UTC "$img" \
    sh /t/gnucompat.sh --raw /o/r || exit 2
  { echo "# SPDX-License-Identifier: MIT"
    echo "# Written by t/gnucompat.sh --regen from the GNU tools of Debian 13; known differences kept by hand"
    for n in $(names); do
      echo "== $n"
      encode "$W/r" "$n"
      if [ -f "$G" ]; then awk -v n="$n" '/^== /{ on = ($2 == n && $3 == "known") } on' "$G"; fi
    done; } > "$G.new" && mv "$G.new" "$G"
  exit;;
esac

D=${1:-build/dialectsh}; case $D in /*) ;; *) D=$PWD/$D;; esac
[ -x "$D" ] || { echo "gnucompat: no executable $D" >&2; exit 2; }
[ $# -gt 0 ] && shift
W=$(mktemp -d) || exit 2; trap 'rm -rf "$W"' EXIT
mkdir "$W/b" "$W/g" "$W/e"
for n in sh grep egrep fgrep sed diff cmp diff3 sdiff patch cat cp rm mkdir touch printf tr sort head tail wc ls \
  od timeout echo test true false; do ln -s "$D" "$W/b/$n"; done
awk -v d="$W/g" '/^#/ && !n { next } /^== /{ n=$2; if (n in k) k[n]++; else k[n]=0; if (f != "") close(f)
  f=d "/" n "." k[n]; printf "" > f; if ($3 == "known") { l=$0; sub(/^== [^ ]+ known /, "", l); print l > (f ".label") }
  next } { print > f }' "$G"
env -i PATH="$W/b" HOME="$W" LC_ALL=C TZ=UTC DSH_NOFALLBACK=1 "$W/b/sh" "$H/gnucompat.sh" --raw "$W/r" "$@" || exit 2
ok=0 bad=0 known=0
for n in $(names); do
  [ -f "$W/r/$n.s" ] || continue
  encode "$W/r" "$n" > "$W/e/$n"
  [ -z "${GNUCOMPAT_OUT:-}" ] || cp "$W/e/$n" "$GNUCOMPAT_OUT/$n"
  if [ -f "$W/g/$n.0" ] && cmp -s "$W/e/$n" "$W/g/$n.0"; then ok=$((ok + 1)); continue; fi
  i=1 hit=
  while [ -f "$W/g/$n.$i" ]; do
    if cmp -s "$W/e/$n" "$W/g/$n.$i"; then hit=$(cat "$W/g/$n.$i.label"); break; fi
    i=$((i + 1))
  done
  if [ -n "$hit" ]; then echo "ok $n known $hit"; known=$((known + 1)); continue; fi
  bad=$((bad + 1))
  echo "BAD $n: $(grep "^$n " "$C" | sed 's/^[^ ]* //')"
  if [ -f "$W/g/$n.0" ]; then diff "$W/g/$n.0" "$W/e/$n" | sed 's/^/  /'; else echo "  no golden"; fi
done
echo "gnucompat: $ok ok, $known known, $bad BAD"
[ $bad = 0 ]
