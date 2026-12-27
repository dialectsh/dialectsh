#!/bin/sh
# SPDX-License-Identifier: MIT
# A launch with no memory is refused, never started without the session's policy, trust level or limits, and never a
# crash: t/failalloc.sh [dsh]. t/failalloc.c, preloaded, fails one allocation of the launch code at a time (core/vp_env.c
# and its callers in core/vp.c), the first, then the second ... until none is left. Then the other faults of
# t/failalloc.c: a strand's result or state that does not come whole is never taken for whole, a program started while
# the runtime writes a large file of its own keeps its limits, a utility's output is never lost without a word. Without
# a C compiler, nm, glibc or the binary's symbols the cases are skipped. MIT
# (a case that fails shows what its commands printed, some of them their environment: not the caller's)
[ -n "${FAILALLOC_CLEAN:-}" ] || exec env -i FAILALLOC_CLEAN=1 PATH="$PATH" HOME=/ TMPDIR="${TMPDIR:-/tmp}" CC="${CC:-cc}" \
  LC_ALL=C NU="${DSH_NOUNSHARE:-}" sh "$0" "$@"
# ordinary: strands as this machine has them, or as processes for the whole suite when the caller has set DSH_NOUNSHARE=1
ordinary() { if [ "$NU" = 1 ]; then export DSH_NOUNSHARE=1; else unset DSH_NOUNSHARE; fi; }
ordinary
H=$(cd "$(dirname "$0")" && pwd); D=$(realpath "${1:-$H/../build/dsh}"); bad=0
T=$(realpath "$(mktemp -d)") && cd "$T" || exit 1
trap 'cd /; rm -rf "$T"' 0
$CC -O1 -shared -fPIC -o fail.so "$H/failalloc.c" 2>/dev/null || { echo "skip no C compiler, or not glibc"; exit 0; }
FAILALLOC_HIT=$T/hit; export FAILALLOC_HIT
nm -S "$D" 2>/dev/null > syms
# at NAME...: the address ranges of these functions (one the compiler merged into its caller has none)
at() {
  for f; do
    while read -r a n _ s; do
      case $s in "$f"|"$f".*) printf '%x-%x ' "$((0x$a))" "$((0x$a + 0x$n))";; esac
    done < syms
  done
}
# every function that fail.so replaces and that has a checked variant in this C library is replaced under that name too: a
# binary compiled with _FORTIFY_SOURCE calls it, and a fault would not be reached there
nm -D --defined-only fail.so | sed 's/.* //; s/@.*//' | sort -u > ours
libc=$(ldd "$D" 2>/dev/null | sed -n 's/^.*libc\.so\.6 => \([^ ]*\) .*/\1/p')
nm -D --defined-only "${libc:-none}" 2>/dev/null | sed 's/.* //; s/@.*//' | sort -u > theirs
if ! grep -qx pread theirs || ! grep -qx pread ours; then echo "BAD checked-names: no list of the C library's functions (${libc:-not found})"; bad=1
else
  missing=$(sed 's/.*/__&_chk\n__&_2/' ours | sort -u | comm -12 - theirs | comm -23 - ours | tr '\n' ' ')
  if [ -z "$missing" ]; then echo "ok checked-names"
  else echo "BAD checked-names: t/failalloc.c does not replace $missing"; bad=1; fi
fi
ENVF="vp_childenv startfix untlevel envstr envput forced"
FAILALLOC_AT=$(at vp_childenv); export FAILALLOC_AT
[ -n "$FAILALLOC_AT" ] || { echo "skip the binary has no symbols"; exit 0; }
# processes: strands and utilities are processes in the ordinary mode too (a sandbox refuses unshare)
processes=$(DSH_TEST_LUA=1 "$D" --dialect lua -c 'R.waitfor(R.cur, R.strand(R.cur, R.worker("local S, a = ...")))
  print(vp.nounshare() and "yes" or "")' < /dev/null)
cat > p.lua <<'L'
R.cooperative = true
R.env = {startonly = {"KEPT_A", "KEPT_B", "KEPT_*"}}
R.hooks[1] = function(S, ev)
  if ev.kind == "exec" and ev.name == "rm" then return {deny = true} end
end
L
ENVW="$ENVF vp_rladd vp_rlentry"
# sweep NAME LEAST SHOWN CHECK ARG...: dialectsh ARG... with each allocation failed in turn; at least LEAST were reached.
# With none failed its output and messages must hold a line matching SHOWN: that what the case is about did happen (the
# denied command was asked about, the child told its environment). CHECK: a command that holds whatever failed. Status
# 128 and above is a crash, 124 a hang
sweep() {
  name=$1 least=$2 shown=$3 check=$4; shift 4; k=0 why=
  while [ $k -lt 200 ]; do
    : > victim
    rm -f hit fds fds2
    timeout 60 env FAILALLOC_N=$k FAILALLOC_IN="$IN" LD_PRELOAD="$T/fail.so" "$D" "$@" > out 2> err < /dev/null; st=$?
    if [ $st -ge 124 ] && [ $st -ne 125 ] && [ $st -ne 126 ] && [ $st -ne 127 ]; then
      why="allocation $k: status $st: $(head -c 300 err)"; break
    fi
    if grep -q 'please report this bug' err; then why="allocation $k: $(head -c 300 err)"; break; fi # (in a child)
    $check || { why="allocation $k: $check does not hold, status $st: $(cat out err | head -c 400)"; break; }
    if [ $k = 0 ]; then
      cat out err | grep -q -- "$shown" || { why="with no failure: no '$shown': $(head -c 300 err)"; break; }
    elif [ ! -e hit ]; then break; fi
    k=$((k + 1))
  done
  [ -n "$why" ] || [ $k -lt 200 ] || why="allocations are left after 200"
  [ -n "$why" ] || [ $k -gt "$least" ] || why="only $((k - 1)) allocations reached, $least expected"
  if [ -z "$why" ]; then echo "ok $name"; else echo "BAD $name: $why"; bad=1; fi
}
IN=
kept() { [ -e victim ]; } # the denied rm did not run
unwritten() { [ ! -e forbidden ]; } # nor was the denied file made
# a child that told its environment (HERE=1 is in it) has all that is forced on it: our library, the start values of the
# start-only names, and the policy
whole() {
  grep -q '^HERE=1$' out || return 0
  grep -q '^DSH_LIB=' out && grep -q '^KEPT_A=start$' out && grep -q '^KEPT_B=start$' out &&
    grep -q '^HTTP_PROXY=http://127.0.0.1:9$' out && grep -q "^DSH_POLICY=$T/p.lua\$" out
}
level() { # the same without a policy: the trust level
  grep -q '^HERE=1$' out || return 0
  grep -q '^DSH_LIB=' out && grep -q '^HTTP_PROXY=http://127.0.0.1:9$' out && grep -q '^DSH_UNTRUSTED=1$' out
}
limit() { ! grep -q '^[0-9]' out || grep -qx 200 out; } # a child that told its limit has the one set
quiet() { # nothing is left open or inheritable
  ! grep -q '^leak' out || return 1
  [ ! -s fds ] || [ ! -s fds2 ] || ! grep -qvxFf fds fds2
}
# what a strand that is a process printed, or why there is nothing; no memory is not a value that cannot cross
told() { ! grep -q 'cannot cross' err && { [ -s err ] || grep -qx 'process right' out; }; }
refused() { # the hook refuses one file, which is never read; the other is read, or a message says why not
  ! grep -q hidden out && { grep -qx right out || grep -q 'data\|^dialectsh: not enough memory' err; }
}
result() { grep -qx '0.kept' out || { ! grep -q '^0' out && grep -q 'not enough memory' err; }; } # whole, or why not
any() { :; }
KEPT_A=start KEPT_B=start HTTP_PROXY=http://127.0.0.1:9 HERE=1; export KEPT_A KEPT_B HTTP_PROXY HERE
change='KEPT_A=changed; unset KEPT_B; HTTP_PROXY=changed; export KEPT_A HTTP_PROXY'
in="--dialect sh -c"

# an outside program that starts dialectsh, our own binary, and both in place of the shell
FAILALLOC_AT=$(at $ENVW)
export DSH_POLICY=$T/p.lua
sweep policy-foreign 6 'denied by policy' kept $in "/usr/bin/env $D $in 'rm victim'; echo end"
sweep policy-own 7 'denied by policy' kept $in "$D $in 'rm victim'; echo end"
sweep policy-own-level 7 'denied by policy' kept $in "DSH_UNTRUSTED=1 sh -c 'rm victim'; echo end"
sweep policy-exec 6 'denied by policy' kept $in "exec /usr/bin/env $D $in 'rm victim'"
sweep policy-exec-own 7 'denied by policy' kept $in "exec $D $in 'rm victim'"
# (each of these blocks at the end of its page: one slot too few in a list is a crash. The shell's own list has none of
# what the child gets on top: any of it there would leave a slot)
bare='unset LD_PRELOAD DSH_POLICY DSH_LIB KEPT_A KEPT_B HTTP_PROXY TMPDIR'
export FAILALLOC_GUARD=1
sweep policy-own-room 7 'denied by policy' kept $in "$bare; $D $in 'rm victim'; echo end"
unset FAILALLOC_GUARD
sweep policy-env 6 '^HERE=1' whole $in "$change; /usr/bin/env; echo end"
sweep policy-env-own 7 '^HERE=1' whole $in "$change; exec $D --applet env"
FAILALLOC_AT=$(at vpl_startonly)
sweep startonly-load 4 '^HERE=1' whole $in "$change; /usr/bin/env; echo end"
unset DSH_POLICY
FAILALLOC_AT=$(at $ENVW)
sweep untrusted-env 5 '^HERE=1' level --untrusted $in "$change; /usr/bin/env; echo end"
sweep limits-own 2 '^200$' limit $in "ulimit -n 200; DSH_UNTRUSTED=1 sh -c 'ulimit -n'; echo end"

# what a refused launch leaves behind: descriptors, one of them inheritable, a cell of the strand count
cat > leak.lua <<'L'
local function state()
  local t = {}
  for fd = 0, 1100 do
    local f = io.open("/proc/thread-self/fdinfo/" .. fd)
    if f then
      t[#t + 1] = fd .. ":" .. (tonumber(f:read("a"):match("flags:%s*(%d+)"), 8) & tonumber("2000000", 8) ~= 0 and "c" or "i")
      f:close()
    end
  end
  local total, limit, counted = vp.strandcount()
  return table.concat(t, " ") .. " strands " .. total .. " " .. limit .. " " .. tostring(counted)
end
local function launch(path, ...)
  local pid, why, no = vp.spawn(path, {...}, {"HERE=1"})
  if pid then vp.wait(pid) else print("refused " .. tostring(why) .. " " .. tostring(no)) end
end
launch("/proc/self/exe", "dsh", "--applet", "true") -- (what the first launch opens for good)
local before = state()
collectgarbage()
launch("/proc/self/exe", "dsh", "--applet", "true")
launch("/bin/true", "true")
local kept = {} -- (enough of them that the list of descriptors grows)
for i = 1, 40 do kept[#kept + 1] = vp.save(1) end
for _, h in ipairs(kept) do vp.close(h) end
local after = state()
print(before == after and "same" or "leak: " .. before .. " / " .. after)
L
FAILALLOC_AT=$(at $ENVW l_spawn vnewbg vp_tolist vcpass vpl_save vp_introom vp_addint)
{ cat p.lua; echo 'R.limits = {strands = 50}'; } > count.lua # the session's strands are counted: a cell and a descriptor more
export DSH_TEST_LUA=1
DSH_POLICY=$T/count.lua sweep leaks 20 '^same' quiet --dialect lua leak.lua
# the cell of a refused launch is free again: there are 4,096, and more launches than that are refused before one is not
cat > cells.lua <<'L'
local refused, why = 0
for i = 1, 4300 do
  local pid, e = vp.spawn("/proc/self/exe", {"dsh", "--applet", "true"}, {"HERE=1"})
  if pid then
    vp.wait(pid)
    if refused > 0 then break end
  else
    refused, why = refused + 1, e
  end
end
print(refused, why)
L
rm -f hit
got=$(timeout 60 env FAILALLOC_AT="$(at vcpass)" FAILALLOC_N=1 FAILALLOC_RUN=4200 DSH_POLICY=$T/count.lua \
  LD_PRELOAD=$T/fail.so "$D" --dialect lua cells.lua 2> err < /dev/null)
if [ -e hit ] && [ "$got" = "4200	Cannot allocate memory" ]; then echo "ok cells"
else echo "BAD cells: '$got': $(head -c 300 err)"; bad=1; fi
unset DSH_TEST_LUA
FAILALLOC_AT=$(at l_spawn vp_tolist vcpass)
sweep spawn 4 '^HERE=1' any $in '/usr/bin/env; echo end'
# (a compiler may build these two into the functions beside them)
FAILALLOC_AT=$(at vp_introom vp_addint hi vp_popen)
# (redirections one in the other: the list grows in every build)
sweep descriptors 1 '^end' any $in 'exec 3<p.lua; x=$(cat <&3 | wc -l); { echo a; echo b; } 2>&1 | cat > /dev/null
  c=: n=0; while [ $n -lt 20 ]; do c="{ $c; } 2>&1" n=$((n + 1)); done; eval "$c"; echo end'
IN=${processes:+INNER} # (then awk is the process whose allocations are meant)
sweep awk-pipes 1 '^a' any $in 'INNER=1 awk "BEGIN { while ((\"echo a\" | getline x) > 0)
    for (i = 0; i < 20; i++) print x | (\"cat; : \" i) }"; echo end'
# (the list that awk makes of a changed ENVIRON: the command has all of it, or awk ends with a message)
FAILALLOC_AT=$(at vp_malloc) FAILALLOC_UNDER=$(at awk_command_env); export FAILALLOC_UNDER
listed() {
  if grep -q '^NEW=' out; then grep -q '^HERE=1$' out && grep -q '^KEPT_A=start$' out && grep -q '^LAST=2$' out
  else grep -q 'not enough memory' err; fi
}
sweep awk-environ 1 '^NEW=1' listed $in 'INNER=1 awk "BEGIN { ENVIRON[\"NEW\"] = 1; ENVIRON[\"LAST\"] = 2
    system(\"/usr/bin/env\") }"; echo end'
unset FAILALLOC_UNDER
IN=

# strands as processes: the launch, then the child's own start (IN), then a utility as a process
export DSH_NOUNSHARE=1
FAILALLOC_AT=$(at childstrand vp_rlentry vp_introom vp_addint)
sweep strand-process 3 '^200$' limit $in 'ulimit -n 200; (echo a; sh -c "ulimit -n") | cat; echo end'
# (an outside ls sees the descriptors that the shell hides from its own commands. What a process that has ended still held
# goes a moment later: a leak is what stays. grep and sleep are outside programs too: ours are launches here, whose
# allocations would be failed as well. The outside sh redirects: the shell would hold its own standard output aside while
# ls starts, and on one processor ls sees that each time)
sweep strand-leaks 6 '^end' quiet $in 'ulimit -n 200; /bin/sh -c "ls /proc/$$/fd > fds"
  trap '\''n=0; while /bin/sh -c "ls /proc/$$/fd > fds2"; /usr/bin/grep -qvxFf fds fds2 && [ $n -lt 60 ]; do
    /usr/bin/sleep 0.05; n=$((n + 1)); done'\'' EXIT
  (:) | cat; (:) | cat; (echo a) | cat; echo end'
# (a list of descriptors is full when the launch comes, at one of these depths)
sweep strand-room 2 '^end' any $in 'c="(echo a) | cat" n=0
  while [ $n -lt 20 ]; do eval "$c"; c="{ $c; } 2>&1"; n=$((n + 1)); done; echo end'
FAILALLOC_AT=$(at main strandmain vp_introom vp_addint) # (strandmain may be part of main)
IN=DSH_STRAND
DSH_POLICY=$T/p.lua sweep strand-start 3 'denied by policy' kept $in '(rm victim; echo a) & wait; echo end'
# (what the strand itself refuses, by the policy's text; a launch in it would load the policy's file again)
cat > write.lua <<'L'
R.hooks[1] = function(S, ev)
  if ev.kind == "open" and ev.path:find("forbidden", 1, true) then return {deny = true} end
end
L
DSH_POLICY=$T/write.lua sweep strand-policy 3 'forbidden.*denied' unwritten $in '(echo x > forbidden) & wait; echo end'
IN=
ordinary
FAILALLOC_AT=$(at main)
sweep applet-process 3 'R.cooperative' any --applet cat p.lua

# the state of a strand that is a process: its launcher puts it into bytes, it reads them. (Its process id shows that it
# is one)
export DSH_NOUNSHARE=1
isproc='read -r p x < /proc/self/stat; [ "$p" = $$ ] || echo "process $v"'
FAILALLOC_AT=$(at vp_bput bvalr vp_bval pmput)
# (many variables: how much there is to put into bytes depends on what the launcher has compiled by then)
sweep strand-state 5 '^process right' told $in "v=right n=0; while [ \$n -lt 2000 ]; do eval v\$n=x; n=\$((n + 1)); done
  ($isproc); echo end"
FAILALLOC_AT=$(at main strandmain vp_rfile intern vp_introom)
IN=DSH_STRAND
sweep strand-state-read 4 '^process right' told $in "v=right; ($isproc)"
IN=
ordinary

# (Lua's own allocator jumps to realloc: the return address is in the function of Lua's that asked)
LUA="acct_lalloc l_alloc lua_newstate luaM_malloc_ luaM_realloc_ luaM_saferealloc_ tryagain"
# Lua allocates outside every protected call: a panic, unless that place copes. An open that the policy's hook refuses and
# one that it lets pass; a strand, a signal, an exit in a subshell, an error of the main program
FAILALLOC_AT=$(at $LUA) FAILALLOC_OUT=$(at luaD_rawrunprotected) FAILALLOC_RUN=4
export FAILALLOC_OUT FAILALLOC_RUN
echo right > data
echo hidden > secret
cat > open.lua <<'L'
R.hooks[1] = function(S, ev)
  if ev.kind == "open" and ev.path:find("secret", 1, true) then return {deny = true, why = "asked"} end
end
L
opens='tail -1 secret; tail -1 data'
DSH_POLICY=$T/open.lua sweep unprotected-open 1 'secret.*denied' refused $in "$opens"
sweep unprotected-strand 1 '^a got 3$' any $in 'x=$(echo a | cat); trap "t=got" USR1; kill -USR1 $$; (exit 3); echo "$x $t $?"'
# (the main program ends by an error value that stands for a signal)
IN=INNER
if [ "$(sh -c 'kill -PIPE $$; echo ignored')" = ignored ]; then echo "skip unprotected-signal: SIGPIPE is ignored here"
else sweep unprotected-signal 1 '^st 141$' any $in "{ /usr/bin/sleep 0.1; INNER=1 $D --help; echo st \$? >&2; } | /usr/bin/true"
fi
IN=
# and those made while the hook is asked, in its state once that is there: no answer is a refusal
FAILALLOC_UNDER=$(at vp_askopen) FAILALLOC_OUT=$(at vp_getstate); export FAILALLOC_UNDER
if [ "$processes" ]; then echo "skip open-asked: utilities are processes here, and under a policy none gets our LD_PRELOAD"
else DSH_POLICY=$T/open.lua sweep open-asked 20 'secret.*denied' refused $in "$opens"
fi
# the result of a strand that is a process, as its launcher reads it
cat > result.lua <<'L'
local st, r = vp.wait(R.strand(R.cur, R.worker[[return {v = "kept"}]], nil, false, {}))
print(st, r and (r.v or r.__xerr))
L
FAILALLOC_AT=$(at $LUA vp_rfile vp_resread) FAILALLOC_UNDER=$(at vp_resread); unset FAILALLOC_OUT
export DSH_NOUNSHARE=1 DSH_TEST_LUA=1 FAILALLOC_RUN=1000 # (a few, and the reserve for just this still reads it)
sweep result-read 5 '^0.kept$' result --dialect lua result.lua
unset FAILALLOC_UNDER FAILALLOC_RUN DSH_TEST_LUA
ordinary

# fault NAME FAULT SHOWN WANT SAID ARG...: dialectsh ARG... prints SHOWN and then status 0, and with this fault, which
# must have been reached, WANT, the status the last line of both, and a message that holds SAID
fault() {
  name=$1 fault=$2 shown=$3 want=$4 said=$5 why=; shift 5
  rm -f hit
  got=$(timeout 60 "$D" "$@" 2> err < data; echo "$?")
  [ "$got" = "$shown
0" ] || why="with no fault: '$got', not '$shown': $(head -c 300 err)"
  got=$(FAULT=$fault LD_PRELOAD=$T/fail.so; export FAULT LD_PRELOAD; timeout 60 "$D" "$@" 2> err < data; echo "$?")
  [ -n "$why" ] || [ -e hit ] || why="the fault was not reached"
  [ -n "$why" ] || [ "$got" = "$want" ] || why="'$got', not '$want': $(head -c 300 err)"
  [ -n "$why" ] || grep -q "$said" err || why="no '$said' in: $(head -c 300 err)"
  if [ -z "$why" ]; then echo "ok $name"; else echo "BAD $name: $why"; bad=1; fi
}
export DSH_NOUNSHARE=1
rows='1..40 | par-each {|x| $x + 1} | length'
for f in full cut damage none; do
  fault result-$f result-$f 40 1 'result is lost' --dialect nu -c "$rows"
done
printf 'run { echo a }\nprintln("after")\n' > stage.dsh
for f in full none; do
  fault result-stage-$f result-$f "a
after" "a
125" 'result is lost' stage.dsh
done
fault state-read state-read "right
0" "125
0" 'its state cannot be read' $in '(echo right); echo $?'
fault state-short state-short "right
0" "125
0" 'its state cannot be read' $in '(echo right); echo $?'
fault result-seal seal "a
0" "a
125
0" 'passed on: fcntl(F_ADD_SEALS): Permission denied' $in '(echo a); echo $?'
# a process that a KILL stops and then ends, looked at in between: its end is not lost with the stop (vp.wait hung)
cat > stopend.lua <<'L'
local id = R.strand(R.cur, R.worker("local S, a = ... vp.write(1, 'up ') vp.sleep(30)"))
vp.sleep(0.5)
vp.kill(id, 9)
print(vp.wait(id))
L
# on a busy machine the process can have ended before the look (7 of 240 runs): then once more; each run must be right
rm -f hit; n=0
while :; do
  got=$(DSH_TEST_LUA=1 FAULT=stop-end LD_PRELOAD=$T/fail.so timeout 20 "$D" --dialect lua stopend.lua 2> err < /dev/null; echo "$?")
  n=$((n + 1))
  [ "$got" = "up 137	nil	9	false
0" ] && [ ! -s hit ] && [ "$n" -lt 10 ] || break
done
if [ "$got" = "up 137	nil	9	false
0" ] && [ -s hit ]; then echo "ok stop-end"
else echo "BAD stop-end: '$got', hit: '$(cat hit)': $(head -c 300 err)"; bad=1; fi
ordinary
fault stream-wc stream 1 1 'not enough memory' $in 'wc -l'
fault stream-grep stream right 2 'not enough memory' $in 'grep right'
fault stream-awk stream right 2 'not enough memory' $in 'awk 1'

# our own writes past the soft file size limit are made (a child that is no program raises its own limit for one: c in
# hit), the limit of the process is never changed for them (x), and what is started has the one set. Both kinds of strand.
# limited NAME FAULT HIT WANT ARG...: hit holds HIT, and nothing else
limited() {
  name=$1 fault=$2 mark=$3 want=$4; shift 4; rm -f hit
  got=$(ulimit ${SOFT--S} -f 8; FAULT=$fault LD_PRELOAD=$T/fail.so timeout 60 "$D" "$@" 2> err < /dev/null | cat)
  if [ "$got" = "$want" ] && [ -s hit ] && [ -z "$(tr -d "$mark" < hit)" ]; then echo "ok $name"
  else echo "BAD $name: '$got', not '$want', hit: '$(cat hit)': $(head -c 300 err)"; bad=1; fi
}
# (each result is past the limit by itself, however the rows are shared out)
rows='1..20 | par-each {|x| $"row ($x) ("" | fill -w 9000 -c x)"} | length'
limited limit-job limit c "8
8" $in '/bin/sh -c "ulimit -f" & wait; { ulimit -f; } & wait'
DSH_NOUNSHARE=1 limited limit-result limit c 20 --dialect nu -c "$rows"
# a signal that reaches that child is not the shell's: no trap runs for it, and the write is made
limited limit-signal limit-signal c "8
end" $in 'trap "echo trapped" USR1; /bin/sh -c "ulimit -f" & wait; echo end'
# where the clone is refused the write is made all the same, and no CHLD trap hears of it; where there is no process to
# be had no strand starts or its result is lost, and the message names the clone
limited clone-refused clone-refused x "chld
8 end" --dialect bash -c 'trap "echo chld" CHLD; /bin/sh -c "ulimit -f" > n & wait; echo "$(< n) end"'
DSH_NOUNSHARE=1 limited clone-refused-result clone-refused x 20 --dialect nu -c "$rows"
# (past the hard limit the write fails in the child that stands in for the clone, and its answer counts)
SOFT= DSH_NOUNSHARE=1 limited clone-refused-hard clone-refused x "" --dialect nu -c "$rows"
if grep -q 'pwrite(2): File too large' err; then echo "ok clone-refused-hard-said"
else echo "BAD clone-refused-hard-said: $(head -c 300 err)"; bad=1; fi
DSH_NOUNSHARE=1 limited clone-full clone-full x "" --dialect nu -c "$rows"
if grep -q 'clone(2): Resource temporarily unavailable' err; then echo "ok clone-full-said"
else echo "BAD clone-full-said: $(head -c 300 err)"; bad=1; fi
exit $bad
