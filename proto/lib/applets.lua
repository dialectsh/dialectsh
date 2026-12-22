-- SPDX-License-Identifier: MIT
-- applets.lua - the applet registry (spec/03 "Applets in-process", spec/01 "Phasing out subprocesses"). MIT
-- One row per applet of the binary: NAME STAGE EVIDENCE... . The runtime (lib/rt/resolve.lua, R.inproc) runs an applet in
-- the shell's process, as a thread, only when its stage is thread (or test); every other stage, and an applet without
-- a row, runs as a child (dsh --applet NAME). build.sh (core/appcheck.lua) fails for a compiled-in applet without a
-- row; t/applets.py checks the rows against the binary, the runtime and their evidence.
-- Stages: thread (stage 2), child (stage 1), hostile (stage 1: a parser of hostile input, a child until the owed
-- checks below exist), test (the runtime's own test applets, DSH_TESTAPPLETS=1 builds only: threads).
-- Evidence, the bar a thread row needs whole: gates (the build's symbol and import gates, core/gate.lua), promote
-- (t/promote.py: its cases agree as thread, as child and with the host tool), asan (promote.py's stress run, 8 copies of
-- each case at once in one process, on an ASan build: no report, the same output), cancel (t/applets.py: stopped under
-- timeout, or ending by itself when its work is bounded, with no thread left). Owed by every applet, recorded here
-- once done: tsan (1000 concurrent runs under TSan; blocked by the longjmp exit) and fault (fault injection).
-- A change to an applet's source or to the shim voids its row until the checks are run again; a row whose applet
-- fails one is demoted to child in the same commit. Lines starting with # are comments.
return [[
# stage 2: in the shell's process (filled from the gates, promote.py, an ASan stress run of 8 and t/applets.py)
[          thread   gates promote asan cancel
ascii      thread   gates promote asan cancel
base32     thread   gates promote asan cancel
base64     thread   gates promote asan cancel
basename   thread   gates promote asan cancel
cat        thread   gates promote asan cancel
chgrp      thread   gates promote asan cancel
chmod      thread   gates promote asan cancel
chown      thread   gates promote asan cancel
cksum      thread   gates promote asan cancel
cmp        thread   gates promote asan cancel
comm       thread   gates promote asan cancel
cp         thread   gates promote asan cancel
crc32      thread   gates promote asan cancel
cut        thread   gates promote asan cancel
date       thread   gates promote asan cancel
dirname    thread   gates promote asan cancel
dos2unix   thread   gates promote asan cancel
du         thread   gates promote asan cancel
echo       thread   gates promote asan cancel
egrep      thread   gates promote asan cancel
env        thread   gates promote asan cancel
expand     thread   gates promote asan cancel
false      thread   gates promote asan cancel
fgrep      thread   gates promote asan cancel
find       thread   gates promote asan cancel
getconf    thread   gates promote asan cancel
grep       thread   gates promote asan cancel
groups     thread   gates promote asan cancel
head       thread   gates promote asan cancel
hostname   thread   gates promote asan cancel
iconv      thread   gates promote asan cancel
id         thread   gates promote asan cancel
install    thread   gates promote asan cancel
link       thread   gates promote asan cancel
ln         thread   gates promote asan cancel
ls         thread   gates promote asan cancel
md5sum     thread   gates promote asan cancel
mkdir      thread   gates promote asan cancel
mkfifo     thread   gates promote asan cancel
mktemp     thread   gates promote asan cancel
mv         thread   gates promote asan cancel
nice       thread   gates promote asan cancel
nl         thread   gates promote asan cancel
nproc      thread   gates promote asan cancel
od         thread   gates promote asan cancel
paste      thread   gates promote asan cancel
printf     thread   gates promote asan cancel
readlink   thread   gates promote asan cancel
realpath   thread   gates promote asan cancel
rev        thread   gates promote asan cancel
rm         thread   gates promote asan cancel
rmdir      thread   gates promote asan cancel
sed        thread   gates promote asan cancel
seq        thread   gates promote asan cancel
sha1sum    thread   gates promote asan cancel
sha224sum  thread   gates promote asan cancel
sha256sum  thread   gates promote asan cancel
sha384sum  thread   gates promote asan cancel
sha512sum  thread   gates promote asan cancel
sleep      thread   gates promote asan cancel
sort       thread   gates promote asan cancel
split      thread   gates promote asan cancel
stat       thread   gates promote asan cancel
strings    thread   gates promote asan cancel
sync       thread   gates promote asan cancel
tac        thread   gates promote asan cancel
tail       thread   gates promote asan cancel
tee        thread   gates promote asan cancel
test       thread   gates promote asan cancel
timeout    thread   gates promote asan cancel
touch      thread   gates promote asan cancel
tr         thread   gates promote asan cancel
true       thread   gates promote asan cancel
truncate   thread   gates promote asan cancel
tsort      thread   gates promote asan cancel
tty        thread   gates promote asan cancel
uname      thread   gates promote asan cancel
uniq       thread   gates promote asan cancel
unix2dos   thread   gates promote asan cancel
unlink     thread   gates promote asan cancel
usleep     thread   gates promote asan cancel
wc         thread   gates promote asan cancel
which      thread   gates promote asan cancel
whoami     thread   gates promote asan cancel
xargs      thread   gates promote asan cancel
xxd        thread   gates promote asan cancel
yes        thread   gates promote asan cancel
awk        thread   gates promote asan cancel
# stage 1: a child. The old quarantine list (expr diff hexdump dd shred, xcrash), and applets without the evidence:
# toybox (the multiplexer, it reaches every applet), : (the shell has its own), cal diff fold (they hand every
# call to the host program), factor (a CPU-bound run does not stop when cancelled: it never polls), and those
# with no promote.py case (system state, random or rarely used)
toybox     child    gates
:          child    gates
bc         child    gates
cal        child    gates
count      child    gates
dd         child    gates
df         child    gates
diff       child    gates
expr       child    gates promote
factor     child    gates promote asan
fallocate  child    gates
fold       child    gates
free       child    gates
fstype     child    gates
hexdump    child    gates
logname    child    gates
lsattr     child    gates
man        child    gates
mcookie    child    gates
nohup      child    gates
pgrep      child    gates
pidof      child    gates
pkill      child    gates
ps         child    gates
pwdx       child    gates
shred      child    gates
taskset    child    gates
time       child    gates
top        child    gates
uptime     child    gates
uudecode   child    gates
uuencode   child    gates
watch      child    gates
xcrash     child
# stage 1 until tsan and fault exist (spec/03): parsers of hostile input (archives, compressed data, patches,
# file types; spec/09). gzip is core/applets.c's zlib applet, outside the gates
bzcat      hostile  gates
cpio       hostile  gates
file       hostile  gates
gunzip     hostile  gates
patch      hostile  gates
readelf    hostile  gates
tar        hostile  gates
xzcat      hostile  gates
zcat       hostile  gates
gzip       hostile
# the runtime's own test applets (core/applets.c, DSH_TESTAPPLETS=1): threads, to test a thread's cleanup
xleak      test
xcrasht    test
xgetenv    test
]]
