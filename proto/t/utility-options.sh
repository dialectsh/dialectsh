#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
D=$1
case "$D" in /*) ;; *) D=$PWD/$D;; esac
LIBROOT=$(cd "$(dirname "$0")/../lib" && pwd)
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
# without -u what is older than the archive's entry is replaced, what is newer or of the same age stays (status 0), as
# with GNU cpio 2.15; what cannot be replaced is left as it was
mkdir cp-src cp-new
(cd cp-src && echo new > file && ln -s new link && mkfifo pipe && mkdir dir && echo new > one && ln one two \
  && touch -h -d @1500000000 file link pipe dir one \
  && printf '%s\n' file link pipe dir one two | "$D" --applet cpio -o -H newc 2>/dev/null) > cp.cpio
for age in 1400000000 1500000000 1600000000; do
  rm -rf cp-new; mkdir cp-new cp-new/dir
  (cd cp-new
  for f in file link pipe one two dir/kept; do echo old > $f; touch -d @$age $f; done; ln file other; touch -d @$age dir
  "$D" --applet cpio -i < ../cp.cpio 2> ../cp.err
  echo "$age $? $(cat file one two other dir/kept | tr '\n' ' ')$(readlink link) $(stat -c %F pipe) $(stat -c %h one)"
  grep -c 'not created: newer or same age version exists' ../cp.err || :)
done > cp.out
test "$(cat cp.out)" = "1400000000 0 new new new old old new fifo 2
0
1500000000 0 old old old old old  regular file 1
5
1600000000 0 old old old old old  regular file 1
5"
rm -rf cp-new; mkdir cp-new cp-new/link; echo old > cp-new/link/in; touch -d @1 cp-new/link
if (cd cp-new && "$D" --applet cpio -i link < ../cp.cpio 2> /dev/null); then exit 1; fi
test "$(cat cp-new/link/in) $(ls cp-new)" = "old link"
echo "ok cpio -i replaces what is older"
# GNU ln loses what was in the backup's name here (cp, mv and install refuse it)
printf 'A\n' > lb; printf 'S\n' > lb~
for f in -v -f; do status 1 ln --backup=simple $f lb~ lb; done
test "$("$D" --applet ln --backup=simple ./lb~ lb 2>&1 || cat lb lb~)" = \
  "ln: backing up 'lb' might destroy source;  './lb~' not linked
A
S"
echo "ok ln: a backup is not made over the file to link"
# the backup's name is a second name of the file there: a rename of one onto the other does nothing, and the copy went
# into both (GNU cp, install and mv stop with "File exists")
for c in 'cp -b' 'cp -bl' 'install -b' 'mv -b'; do
  rm -f hb hb~ hn; printf 'old\n' > hb; ln hb hb~; printf 'new\n' > hn
  VERSION_CONTROL=simple "$D" --applet $c hn hb
  test "$(cat hb hb~ | tr '\n' ' ')" = "new old "
done
echo "ok a backup whose name is a second name of the file"
# a call that fails leaves the file and its older backup as they were (GNU loses the older backup)
for c in 'cp -b /proc/self/mem' 'cp -bf /proc/self/mem' 'cp -b --remove-destination /proc/self/mem' \
  'install -b /proc/self/mem' 'cp -bl /proc/version' 'ln -b /proc/version' 'ln -bf /proc/version'; do
  rm -f fb fb~; printf 'now\n' > fb; printf 'older\n' > fb~
  if VERSION_CONTROL=simple "$D" --applet $c fb 2> /dev/null; then exit 1; fi
  test "$c $(cat fb fb~ | tr '\n' ' ')$(ls -A | grep -c '^\.[cl][pn]-' || :)" = "$c now older 0"
done
echo "ok a failure keeps the older backup"
# also one that comes when the file was moved aside already: the opened source cannot be looked at
# Trace the fstat family: glibc can implement fstat with newfstatat and AT_EMPTY_PATH.
if command -v strace > /dev/null && strace -P "$PWD/fb" -o /dev/null -e inject=%fstat:error=EIO true 2> /dev/null; then
  echo new > fsrc
  if VERSION_CONTROL=simple strace -f -o /dev/null -P "$PWD/fsrc" -e trace=%fstat -e inject=%fstat:error=EIO \
    "$D" --applet cp -b fsrc fb 2> /dev/null; then exit 1; fi
  test "$(cat fb fb~ | tr '\n' ' ')$(ls -A | grep -c '^\.cp-' || :)" = "now older 0"
  echo "ok a failure after the backup puts it back"
else echo "skip a failure after the backup: no strace"; fi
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

# Byte mode is local to one awk invocation and leaves its environment intact.
got=$(LC_ALL=C.UTF-8 DSH_NOFALLBACK=1 "$D" -c '
  for mode in -b --characters-as-bytes ""; do
    awk $mode '\''BEGIN { print length("β"), split("aβc", a, ""), "β" ~ /^..$/, ENVIRON["LC_ALL"] }'\''
  done')
test "$got" = '2 4 1 C.UTF-8
2 4 1 C.UTF-8
1 3 0 C.UTF-8'
echo 'ok awk explicit byte mode and UTF-8 default'

# Configure probes run time both directly and through env.
timing=$("$D" -c 'command time -f "%e %M" true; env time --format="%e %M" true' 2>&1)
test "$(printf '%s\n' "$timing" | grep -Ec '^[0-9]+\.[0-9][0-9] [1-9][0-9]*$')" = 2
rc=0
timing=$("$D" --applet time -f '%C\t%x %%' false 2>&1) || rc=$?
test "$rc" = 1
test "$timing" = "$(printf 'false\t1 %%')"
echo 'ok time format and exit status'

# DXM2 utility regressions, with no external utility fallback.
status 1 envsubst -z
status 2 patch --not-an-option
"$D" --applet tput -T xterm-256color bce >cap
test ! -s cap
status 1 tput -T xterm-256color hc
printf 'one\ntwo\n' >numbered
"$D" --applet pr -tn -N 7 numbered >numbers
grep -q '7.*one' numbers
grep -q '8.*two' numbers
"$D" --applet who -H /dev/null | grep -q '^NAME.*LINE.*TIME.*COMMENT'
# (a slim image, Ubuntu's without netbase, has no list of services to look in)
if grep -Eqs '^http[[:space:]]+80/tcp' /etc/services /usr/etc/services; then
  "$D" --applet getent services http | grep -Eq '^http +80/tcp'
  "$D" --applet getent services 80/tcp | grep -Eq '^http +80/tcp'
  echo 'ok getent services by name and port'
else echo 'skip getent services by name and port (no /etc/services with http)'; fi
printf '\377\000' >unknown
PATH=/nonexistent "$D" -c 'file -b unknown' | grep -qx data
printf '\377 x\n' | "$D" --applet column -t | grep -Fq '\xff'
"$D" -c 'ps -o pid,ppid,pgid,sid,tty,stat,comm,args -p $$' >process
grep -q 'PID.*PPID.*PGID.*SID.*TT.*STAT.*COMMAND.*COMMAND' process
"$D" --applet b2sum --tag numbered >checksum
"$D" --applet b2sum -c checksum | grep -qx 'numbered: OK'
printf 'malformed\n' >checksum
status 1 b2sum -c checksum
mkdir patches
printf 'old\n' >patches/old
printf 'gone\n' >patches/gone
cat >combined.patch <<'PATCH'
diff --git a/old b/new
similarity index 100%
rename from old
rename to new
diff --git a/exec b/exec
new file mode 100755
--- /dev/null
+++ b/exec
@@ -0,0 +1 @@
+hello
diff --git a/gone b/gone
deleted file mode 100644
--- a/gone
+++ /dev/null
@@ -1 +0,0 @@
-gone
PATCH
"$D" --applet patch -d patches -p1 <combined.patch
test ! -e patches/old
test ! -e patches/gone
test -x patches/exec
test "$(cat patches/new)" = old
test "$(cat patches/exec)" = hello
"$D" --applet csplit -s -b '%03d.txt' numbered 2
test -f xx000.txt
test -f xx001.txt
echo 'ok DXM2 utility options and combined git patch'
"$D" --applet iconv -l | grep -q '^IBM'
rc=0
LC_ALL=DXM2_missing_locale "$D" --applet iconv </dev/null >/dev/null 2>&1 || rc=$?
test "$rc" = 0
printf 'abc' >cmp-a
printf 'ab' >cmp-b
rc=0
LC_ALL=C "$D" --applet cmp -i 1 cmp-a cmp-b 2>cmp-error || rc=$?
test "$rc" = 1
grep -q 'after byte 1, in line 1' cmp-error
rc=0
printf 'a\nb\n' | "$D" --applet csplit - 5 >split-count 2>/dev/null || rc=$?
test "$rc" = 1
test "$(cat split-count)" = 4
test ! -e xx00
"$D" --applet locale -av >locale-list
if test -e /usr/lib/locale/en_US.utf8/LC_IDENTIFICATION; then
  grep -q '^locale: en_US.utf8' locale-list
  grep -q 'codeset | UTF-8' locale-list
fi
echo 'ok DXM2 encoding, locale, cmp and split diagnostics'
printf 'same\na\nlast\n' >merge-a
printf 'same\nb\nlast\n' >merge-b
rc=0
printf 'r\n' | "$D" --applet sdiff -o merged merge-a merge-b >merge-display || rc=$?
test "$rc" = 1
cmp merged merge-b
rc=0
"$D" --applet diff --sdiff-merge-assist merge-a merge-b >assist || rc=$?
test "$rc" = 1
grep -qx 'i1,1' assist
grep -qx 'c1,1' assist
test "$("$D" -c 'stdbuf -oL false; echo survived')" = survived
echo 'ok DXM2 sdiff merge and stdbuf continuation'
# what stdbuf asks for reaches the utilities that a shell of ours starts: the second line is not written before the
# first has come out (or has not, within 10 s). Our bash looks for stdbuf on PATH, where not every machine has one
mkdir named
ln -s "$D" named/stdbuf
for asked in '-oL awk {print}' '-oL cut -c1-3' '-o0 cut -c1-3' '-o2 cut -c1-3' '-oL tr a a' '-oL uniq'; do
  : >early
  { echo one; echo two
    n=0; while [ ! -s early ] && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done
    [ ! -s early ] || echo three; } |
    PATH=$PATH:$PWD/named "$D" --dialect bash -c "stdbuf ${asked%% *} sh -c '${asked#* }; :'" >early
  sed -n 3p early | grep -q "^thr" || { echo "BAD stdbuf $asked: written only at the end"; exit 1; }
done
: >early
{ n=0; while [ ! -s early ] && [ $n -lt 5 ]; do sleep 0.1; n=$((n+1)); done; [ ! -s early ] || echo early; } |
  PATH=$PATH:$PWD/named "$D" --dialect bash -c "stdbuf -e200 sh -c 'cut -c1-3 nofile -; :'" 2>early | cat >late
test -z "$(cat late)" || { echo "BAD stdbuf -e200: standard error was written at once"; exit 1; }
grep -q nofile early
echo 'ok stdbuf reaches the utilities of a shell of ours'
for utility in patch diff sdiff cmp iconv ps getent tput locale envsubst csplit pr b2sum who stdbuf file; do
  "$D" --applet "$utility" --version | grep -Eq "^$utility \(dialectsh\) [0-9]+\.[0-9]+"
done
echo 'ok DXM2 utility version identity'
# Context headers retain the file's timestamp when no labels were supplied, in GNU diff -c's ctime form.
rc=0
"$D" --applet diff -c merge-a merge-b >context-diff || rc=$?
test "$rc" = 1
grep -Eq '^\*\*\* merge-a[[:space:]]+[A-Z][a-z]{2} [A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$' context-diff
rc=0
LC_ALL=C "$D" --applet cmp --bytes=5 cmp-a cmp-b 2>cmp-error || rc=$?
test "$rc" = 1
grep -q 'after byte 2, in line 1' cmp-error
PATH=/nonexistent "$D" -c 'file -b --mime-type unknown' | grep -qx application/octet-stream
printf 'malformed\n' >>checksum
rc=0
"$D" --applet b2sum -c checksum >checksum-result 2>checksum-warning || rc=$?
test "$rc" = 1
grep -q 'improperly formatted' checksum-warning
echo 'ok DXM2 context headers, bounded cmp and binary MIME'
"$D" --applet b2sum --tag numbered >mixed-checksums
printf 'malformed\n' >>mixed-checksums
"$D" --applet b2sum -c mixed-checksums >mixed-result 2>mixed-warning
grep -qx 'numbered: OK' mixed-result
grep -q 'improperly formatted' mixed-warning
for capability in am bce km mir msgr npc mc5i xenl; do
  "$D" --applet tput -T xterm-256color "$capability" >cap
  test ! -s cap
done
echo 'ok DXM2 mixed checksums and terminal boolean capabilities'

# Small Debian compatibility blockers.
printf 'hello\n' > iconv-input
test "$("$D" --applet iconv -f UTF-8 -t UTF-8 -o - iconv-input)" = hello
test ! -e ./-
status 0 file missing-dxf4
"$D" --applet file missing-dxf4 | grep -q 'cannot open'
test "$(LC_ALL=C "$D" --applet locale decimal_point thousands_sep grouping)" = '.

-1'
test "$(TERM=xterm "$D" --applet tput cols lines)" = '80
24'
"$D" --applet getent ahosts 192.0.2.1 > addresses
test "$(wc -l <addresses)" -eq 3
for kind in STREAM DGRAM RAW; do grep -q "$kind" addresses; done
test "$("$D" --applet numfmt --suffix=B --invalid=warn badB 2>err)" = bad
"$D" --applet numfmt --debug --padding=8 --format=%f 1 >out 2>err
grep -q padding err
"$D" -c 'ps -p $$ -o cmd=' >command-line
grep -q 'ps -p' command-line
"$D" --applet ps -A -f -o cmd= >native-commands
grep -q utility-options native-commands
echo 'ok small applet blockers'

DSH_TEST_LUA=1 DXF4_LIB="$LIBROOT" "$D" --dialect lua -c '
local root=os.getenv("DXF4_LIB")
local removed=false
local held=setmetatable({}, {__close=function() end})
function held:stat() return {dev=1,ino=2} end
function held:unlink() removed=true end
local fs={renameh=function() return true end,hold=function() return held end}
local E=setmetatable({package={preload={dgz=function() return {} end,dfs=function() return fs end}}}, {__index=_G})
local C=assert(loadfile(root.."/clitools/gzipc.lua","t",E))()
for _,name in ipairs{"gzip","gunzip","uncompress"} do
  removed=false
  local target={same=function() return true end,fsyncdir=function() return nil,"I/O error",5 end}
  local x={output=name,target=target,temp=held,replacement=true}
  local ok,why,eno=C.publish(x)
  assert(not ok and eno==5 and not removed)
end
local closed=false
local E2=setmetatable({io={stdout={flush=function() return true end}},
  vp={save=function(fd) return fd end,close=function(fd) closed=fd==1 return nil,"No space left on device",28 end}}, {__index=_G})
local sys=assert(loadfile(root.."/clitools/clilib.sys.lua","t",E2))()
local ok,why,eno=sys.finish(1)
assert(not ok and eno==28 and closed)
print("ok publish fsync failure and close-only ENOSPC")'

# AR11 utility blockers.
test "$(printf abc | LC_ALL=C.UTF-8 "$D" --applet iconv -f UTF-8)" = abc
test "$(printf abc | LC_ALL=unavailable.UTF-8 "$D" --applet iconv -f UTF-8)" = abc
echo 'ok iconv locale target'
printf '#include <stdio.h>\nint x;\n\0\0' >cnul
test "$("$D" --applet file -b cnul)" = 'C source, ASCII text'
test "$("$D" --applet file -bi cnul)" = 'text/x-c; charset=binary'
echo 'ok file source with trailing NULs'
test "$(printf 'a\0b c\nd e\n' | "$D" --applet column -t)" = 'a
d  e'
test "$(printf 'a\fb\n' | "$D" --applet pr -T)" = 'a
b'
test "$(printf '\fa\n\fb\f\fc\n' | "$D" --applet pr -T)" = 'a
b
c'
echo 'ok column NUL and pr form feed'
printf x >nums
"$D" --applet b2sum nums | sed 's/  / /' >sums
test "$("$D" --applet b2sum -c sums)" = 'nums: OK'
"$D" --applet who "$PWD/absent-utmp" >who-output
test ! -s who-output
for size in 1k K; do test "$("$D" --applet stdbuf -o"$size" echo hi)" = hi; done
mkdir nointerp
printf '#!/nonexistent/interpreter\n' >nointerp/job
chmod +x nointerp/job
rc=0
PATH=$PWD/nointerp "$D" --applet stdbuf -oL job >/dev/null 2>&1 || rc=$?
test "$rc" = 127
echo 'ok b2sum who and stdbuf'
test "$("$D" --applet tput -T xterm-256color cup)" = "$(printf '\033[%%i%%p1%%d;%%p2%%dH')"
for cap in blink csr cvvis dch dch1 acsc cbt; do
  "$D" --applet tput -T xterm-256color "$cap" >cap-output
  test -s cap-output
done
echo 'ok tput missing capabilities'
test "$(LC_ALL=C "$D" --applet locale abday)" = 'Sun;Mon;Tue;Wed;Thu;Fri;Sat'
test "$(LC_ALL=C "$D" --applet locale -k LC_NUMERIC)" = 'decimal_point="."
thousands_sep=""
grouping=-1'
LC_ALL=C "$D" --applet locale LC_TIME >locale-time
grep -q 'Sun;Mon;Tue' locale-time
test "$(wc -l <locale-time)" -eq 28
test "$(LC_ALL=C "$D" --applet locale alt_mon)" = "$(LC_ALL=C "$D" --applet locale mon)"
test "$(LC_ALL=C "$D" --applet locale yesexpr noexpr)" = '^[yY]
^[nN]'
echo 'ok locale categories and keywords'
"$D" --applet getent ahosts localhost >localhost-addresses
if grep -q '^::1.*localhost' /etc/hosts; then
  test "$(head -n 1 localhost-addresses | awk '{print $1}')" = ::1
fi
grep -q '^127.0.0.1 ' localhost-addresses
echo 'ok getent hosts order'
"$D" --applet ps -lp $$ >ps-long
grep -q ADDR ps-long
! grep -q BIT ps-long
awk 'NR==1 {for(i=1;i<=NF;i++) if($i=="PRI") p=i} NR==2 {if($p<60) exit 1}' ps-long
"$D" --applet ps -fp $$ >ps-full
! grep -Eq '[0-9][0-9]:[0-9][0-9]:00' ps-full
echo 'ok ps procps columns'
# Endless input must produce output before EOF. timeout owns the entire pipeline.
timeout 5 sh -c 'yes x | tr -d "\n" | "$1" --applet envsubst | head -c 3' sh "$D" >stream-output
test "$(cat stream-output)" = xxx
echo 'ok envsubst streaming'
mkdir versions
(cd versions; for f in a1 a01 a001 a10 a9 file1.2 file1.10 file1.02; do : >"$f"; done)
test "$("$D" --applet ls -v versions | tr '\n' ' ')" = 'a001 a01 a1 a9 a10 file1.02 file1.2 file1.10 '
echo 'ok ls -v version order'
# A line that spans two reads stays in its part, from a file and from a slow pipe.
mkdir parts
(
  cd parts
  awk 'BEGIN { for (i = 1; i <= 400; i++) printf "%0" (400 + i % 7) "d\n", i }' >../numbers
  "$D" --applet split -l 1 ../numbers
  test "$(ls | wc -l)" -eq 400
  cat x* | cmp - ../numbers
  { printf ab; sleep 0.3; printf 'c\nd\n'; sleep 0.3; printf 'e\n'; } | "$D" --applet split -l 2 - p
  test "$(cat paa)" = 'abc
d'
  test "$(cat pab)" = e
)
echo 'ok split -l at the borders of its reads'
# Every utility written in Lua says so and fails when its standard output cannot be written (lib/rt/utilout.lua). The
# three that take neither option are left out; the gzip scripts are run by sh.
if [ -c /dev/full ]; then
  names=$(cd "$LIBROOT/cmd" && ls | sed -n 's/^\([^_].*\)\.lua$/\1/p')
  test "$(echo "$names" | wc -l)" -ge 70
  for name in $names; do
    case $name in httpd | more) continue ;; esac
    rc=0
    "$D" --applet "$name" --version >/dev/full 2>said || rc=$?
    if [ "$rc" = 0 ] || ! [ -s said ]; then echo "$name --version: status $rc: $(cat said)"; exit 1; fi
  done
  echo 'ok version texts report a failed write'
  printf 'Name\tValue\na\tb\n' >table
  while read -r want command; do
    rc=0
    # shellcheck disable=SC2086
    "$D" --applet $command <table >/dev/full 2>said || rc=$?
    if [ "$rc" != "$want" ] || ! grep -q 'No space left on device' said || [ "$(wc -l <said)" != 1 ]; then
      echo "$command: status $rc: $(cat said)"
      exit 1
    fi
  done <<'LIST'
1 sum table
1 split -n 1/2 table
1 split --verbose -l 1 table full-
1 column table
1 column -t table
1 column -J -N a table
1 csplit table 2
1 getent hosts localhost
1 getopt ab -- -a
1 locale charmap
1 b2sum table
1 tac table
1 nl table
1 fmt table
1 fold table
1 shuf table
2 printenv PATH
2 cmp -l table sample.zip
4 sed p table
2 diff -q table sample.zip
125 env
LIST
  echo 'ok a lost write to standard output is an error'
  rc=0
  "$D" --applet zip lost.zip table >/dev/full 2>said || rc=$?
  test "$rc" = 14
  grep -q 'zip: write error: No space left on device' said
  "$D" --applet unzip -p lost.zip | cmp - table
  "$D" -c 'echo a >f1; echo b >f2; sum f1 >/dev/full 2>/dev/null; sum f1 f2 >out; echo $?' >said
  test "$(cat said)" = 0
  # nor is it that of the shell's own command before it
  "$D" -c 'echo x >/dev/full; sum f1 >out; echo $?' >said 2>/dev/null
  test "$(cat said)" = 0
  # a closed pipe is told by its signal, or by a message when that is ignored
  "$D" --dialect bash -c '{ sleep 0.2; sum f1; } 2>said | true; echo ${PIPESTATUS[0]} $(cat said)' >pipe
  # (this test may itself have been started with the signal ignored, as in GitHub's CI, and no shell can undo that)
  died=141
  [ "$(sh -c 'kill -PIPE $$; echo ignored')" != ignored ] || died='1 sum: write error: Broken pipe'
  test "$(cat pipe)" = "$died"
  "$D" --dialect bash -c 'trap "" PIPE; { sleep 0.2; sum f1; } 2>said | true; echo ${PIPESTATUS[0]} $(cat said)' >pipe
  test "$(cat pipe)" = '1 sum: write error: Broken pipe'
  echo 'ok a later write, an archive and a closed pipe'
  for front in make just ninja task zsh nu; do
    rc=0
    "$D" --dialect "$front" --version >/dev/full 2>said || rc=$?
    if [ "$rc" = 0 ] || ! [ -s said ]; then echo "$front --version: status $rc: $(cat said)"; exit 1; fi
  done
  echo 'ok a frontend reports the lost text of --version'
else
  for n in 1 2 3 4; do echo "skip lost writes $n: no /dev/full"; done
fi
