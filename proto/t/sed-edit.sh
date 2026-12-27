#!/bin/sh
# SPDX-License-Identifier: MIT
# Failures GNU sed cannot serve as the reference for.
set -eu
D=$(realpath "${1:-build/dsh}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
printf 'A\n' > first
printf 'B\n' > second
refuse() {
  status=0
  "$@" 2>err || status=$?
  if [ "$status" != 4 ]; then
    echo "$* returned $status, expected 4" >&2
    cat err >&2
    exit 1
  fi
}
cp first f
cp second f.bak
for pair in 'f f.bak' 'f.bak f' 'f ./f' 'f ./f.bak'; do
  refuse "$D" --applet sed -i.bak 's/[AB]/X/' $pair
  cmp first f
  cmp second f.bak
  test ! -e f.bak.bak
done
echo 'ok sed backup collisions'
"$D" --applet sed -i.bak s/A/X/ f
cmp first f.bak
grep -qx X f
if command -v strace >/dev/null && strace -o trace -e inject=renameat:error=EIO:when=2 true; then
  mkdir edit
  cp first edit/f
  refuse strace -f -o trace -e inject=renameat:error=EIO:when=2 "$D" --applet sed -i.bak s/A/X/ edit/f
  grep -q 'renameat.*EIO.*INJECTED' trace
  grep -q 'renameat(.*"edit/sed.*EIO' trace
  cmp first edit/f
  test "$(ls -A edit)" = f
  echo 'ok sed publication failure'
else
  echo 'skip sed publication failure (strace injection unavailable)'
fi
cp first g
cp second old-g
refuse "$D" --applet sed -i'old-*' s/A/X/ g old-g
grep -q 'no file was edited' err
cmp first g
cmp second old-g
cp second 'gold-*'
"$D" --applet sed -i'old-*-*' s/A/X/ g
cmp first old-g-g
cp first g
"$D" --applet sed -i'old-*' s/A/X/ g
cmp first old-g
cmp second 'gold-*'
grep -qx X g
echo 'ok sed backup patterns'
test "$(echo aa | "$D" --applet sed --posix 's/a\+/X/')" = aa
test "$(printf 'ö\n' | LC_ALL=C "$D" --applet sed -n l)" = '\303\266$'
echo 'ok sed POSIX and C locale'
printf 'a\nb' >source
for script in '2p;2Q' '$p;$Q' 'N' 'h;g' 'n' 's/b/b/'; do
  cp source f
  "$D" --applet sed -i "$script" f
  cmp source f
  "$D" --applet sed "$script" source >out
  cmp source out
done
"$D" --applet sed '2Q' source >out
printf 'a\n' | cmp - out
"$D" --applet sed -n 's/b//p;p' source >out
printf 'a\n\n' | cmp - out
"$D" --applet sed -n 'w saved' source
cmp source saved
printf 'a\nb\nc' | "$D" --applet sed 2q >out
printf 'a\nb\n' | cmp - out
echo 'ok sed unterminated records'

for locale in C C.UTF-8; do
  test "$(printf 'ö\n' | LC_ALL=$locale "$D" --applet sed -n l)" = '\303\266$'
done
printf 'foo\nbar' >source
printf 'foo\nbar\n' >terminated
for script in '2q' '$q'; do
  for flags in '' '-s'; do
    "$D" --applet sed $flags "$script" source >out
    cmp terminated out
  done
  cp source f
  "$D" --applet sed -i "$script" f
  cmp terminated f
  "$D" --applet sed -n "$script" source >out
  test ! -s out
done
for script in '2Q' '$Q'; do
  "$D" --applet sed "$script" source >out
  printf 'foo\n' | cmp - out
  "$D" --applet sed -n "$script" source >out
  test ! -s out
  "$D" --applet sed -s "$script" source >out
  printf 'foo\n' | cmp - out
  cp source f
  "$D" --applet sed -i "$script" f
  printf 'foo\n' | cmp - f
done
"$D" --applet sed -n '$p' source >out
printf bar | cmp - out
printf 'foo\n' | "$D" --applet sed F >out
printf '%s\n' - foo | cmp - out
"$D" --applet sed -n 'F;p' first second >out
printf 'first\nA\nsecond\nB\n' | cmp - out
"$D" --applet sed -sn 'F;p' first second >out
printf 'first\nA\nsecond\nB\n' | cmp - out
echo 'ok sed quit, filenames and byte listing'
# x is a flag of tar's --transform, not of sed's s command (GNU sed 4.9's message)
for script in s/a/b/x s/a/b/gx; do
  if echo a | "$D" --applet sed "$script" >out 2>err; then exit 1; fi
  test ! -s out
  echo "sed: -e expression #1, char ${#script}: unknown option to \`s'" | cmp - err
done
echo 'ok sed s flags'
