#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
D=$1
case "$D" in /*) ;; *) D=$PWD/$D;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
status() {
  want=$1
  shift
  rc=0
  "$D" --applet "$@" >/dev/null 2>&1 || rc=$?
  test "$rc" = "$want"
  echo "ok $1 status $want"
}
status 125 timeout --signal=BADNAME 2 true
PATH=/nonexistent status 125 env --bad-option
test "$(env -i "$D" --applet env)" = ""
test "$("$D" --applet env -i =empty)" = "=empty"
echo "ok env preserves empty environment and empty name"
status 1 xargs -s 6 printf </dev/null
test "$(echo 'first LAST more' | "$D" --applet xargs -E LAST)" = first
test "$(head -c 130000 /dev/zero | tr '\000' z | "$D" --applet xargs | wc -c)" -eq 130001
echo "ok xargs marker and default size"
test "$(echo task | "$D" --applet xargs --process-slot-var=JOB sh -c 'echo "$JOB"')" = 0
mkfifo ready
test "$(echo a b | "$D" --applet xargs -P2 -n1 --process-slot-var=JOB sh -c '
  if [ "$0" = a ]; then read token <ready; else echo go >ready; fi
  echo "$JOB"
' | sort)" = "0
1"
echo "ok xargs slot assignments"
id=$("$D" --applet uuidgen -r)
test "$id" != "$("$D" --applet uuidgen)"
echo "$id" | grep -Eq '^[0-9a-f]{8}(-[0-9a-f]{4})-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
echo "ok random UUID format"
printf 'abc' > sample
"$D" --applet zip -q sample.zip sample
rm sample
"$D" --applet unzip -v sample.zip | grep -q '352441c2  sample$'
test ! -e sample
status 2 unzip -q -d missing/sub sample.zip
test ! -e missing
echo "ok unzip listing and missing parent"
status 4 getopt --test
status 1 getopt -o k: -- -k
test "$("$D" --applet getopt -o qk: -l tag:: -- "a'b" -qkfoo --tag=x)" = " -q -k 'foo' --tag 'x' -- 'a'\''b'"
test "$("$D" --applet getopt z item -z)" = " -z -- item"
echo "ok getopt permutation and quoting"
test "$(printf '  blue\n  sky now\n\n猫 猫' | "$D" --applet fmt -w 11)" = "  blue sky
  now

猫 猫"
echo "ok fmt paragraph breaks and indentation"
test "$("$D" --applet file -b .)" = directory
ln -sf sample.zip pagelink
test "$("$D" --applet file -bh pagelink)" = "symbolic link to sample.zip"
printf '\312\376\272\276\000\000\000\075' | "$D" --applet file - | grep -q 'version 61.0'
printf '!<arch>\n' > empty.a
"$D" --applet file empty.a | grep -q 'ar archive'
printf '07070200000000' | "$D" --applet file - | grep -q 'cpio archive'
printf '7z\274\257\047\034\001\002' | "$D" --applet file - | grep -q 'version 1.2'
echo "ok file metadata and binary headers"
printf '\177ELF\007' > odd
"$D" --applet file odd | grep -q 'unknown class'
printf '\312\376\272\276\000\000\000\001\000\000\000\007%016d' 0 | "$D" --applet file - | grep -q 'Mach-O.*i386'
echo "ok file executable headers"
test "$(printf 'raw' | "$D" --applet more)" = raw
printf 'page\n' > chapter
test "$("$D" --applet more chapter)" = "::::::::::::::
chapter
::::::::::::::
page"
echo "ok more distinguishes pipes and named files"
printf '%0144d' 0 | tr 0 x > block
digest=74b20692cc69d85bc41b5f6c4688515e97fdd7328ec2d854c77dad8d
test "$("$D" --applet sha3sum block - <block)" = "$digest  block
$digest  -"
echo "ok sha3sum exact block and stdin"
test "$("$D" --applet unicode 41-42 é)" = "U+0041 : A
U+0042 : B
U+00E9 : é : 0xc3 0xa9"
status 1 unicode d800
echo "ok unicode range and UTF-8 bytes"
mkdir tree
printf 'payload\n' > tree/data
echo tree/data | "$D" --applet cpio -pd copy
test "$(cat copy/tree/data)" = payload
echo "ok cpio pass-through creates parent directories"
if command -v script >/dev/null 2>&1; then
  script -qec "printf 'short page\\n' | '$D' --applet more" /dev/null </dev/null | grep -q 'short page'
  echo "ok more accepts piped input on a terminal"
fi
dd if=/dev/zero of=volume bs=2048 count=1 2>/dev/null
printf '\123\357' | dd of=volume bs=1 seek=1080 conv=notrunc 2>/dev/null
printf 'scratch' | dd of=volume bs=1 seek=1144 conv=notrunc 2>/dev/null
test "$("$D" --applet blkid -o value -s LABEL volume)" = scratch
test "$("$D" --applet blkid volume)" = 'volume: LABEL="scratch" TYPE="ext2"'
printf '\100' | dd of=volume bs=1 seek=1120 conv=notrunc 2>/dev/null
test "$("$D" --applet blkid -s TYPE -o value volume)" = ext4
: >volume
status 2 blkid volume
echo "ok blkid image tags and feature flags"
mkdir -p pages/doc
printf 'local page' >'pages/doc/a b.txt'
ln -s ../../chapter pages/doc/link
ln -s .. pages/out
request() {
  printf '%s /%s HTTP/1.0\r\n\r\n' "$1" "$2" | "$D" --applet httpd pages | tr -d '\r'
}
test "$(request GET 'doc/a%20b.txt?v=1' | tail -1)" = 'local page'
request HEAD 'doc/a%20b.txt' >headers
grep -qx 'Content-Length: 10' headers
grep -qx 'Content-Type: text/plain' headers
test -z "$(sed '1,/^$/d' headers)"
for path in doc/link out/chapter %2e%2e/chapter; do
  request GET "$path" | grep -q '^HTTP/1.0 404 '
done
echo "ok httpd reads regular files beneath the document root"
