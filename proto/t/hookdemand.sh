#!/bin/sh
# SPDX-License-Identifier: MIT
# A signal reaches Lua code that runs no command and calls no C function (a busy loop) within a bounded time, in
# every state and coroutine that can run it: the main strand, an in-process strand, a coroutine, a policy hook's
# state, the sandbox; and where Lua runs with hooks off (a finalizer), what happens instead. The strand's count hook
# is set only while a signal is pending (core/vp_hook.c, the VM's poll from core/mklvm.lua); these cases define what
# that must keep. usage: t/hookdemand.sh [dsh]
# NEG=1 (a development build): the poll is left off (DSH_NOPOLL=1) and every case marked H must then hang; a case
# that would pass without the poll does not test it. Each case has a watchdog: a hang fails, it never blocks the run.
H=$(realpath "$(dirname "$0")/.."); D=$(realpath "${1:-$H/build/dsh}"); T=$(mktemp -d); cd "$T" || exit 1
ulimit -v "${VLIMIT:-4000000}"; { ulimit -u 9000 2>/dev/null || ulimit -p 9000; }
NEG=${NEG:-0}; LIM=${LIM:-3000}; bad=0
[ "$NEG" = 1 ] && export DSH_NOPOLL=1
export DSH_TEST_LUA=1 # a release build runs the lua dialect only for tests
# each case runs in a process group of its own (setsid: a background job is no group leader, so it does not fork and
# the pid is the group's); the group is killed after the case, so a strand or nested shell it left cannot outlive it
command -v setsid > /dev/null || { printf 'BAD\tpreflight: no setsid\n'; exit 1; }
# gkill PID [reaped]: kill the group PID leads, else PID itself while it is still our unreaped child (a reaped PID may
# be another process's by now); dash takes no "--" before a negative pid. cur: the running case's group, the only one
# the EXIT trap kills
gkill() { kill -9 "-$1" 2>/dev/null || { [ -z "$2" ] && kill -9 "$1" 2>/dev/null; }; return 0; }
cur=
trap '[ -n "$cur" ] && gkill $cur; cd /; rm -rf "$T"' EXIT
# preflight: the binary runs each dialect the cases use
for d in sh bash dsh lua; do
  case $d in
    lua) o=$("$D" --dialect lua -c 'print("pre")' 2>&1);;
    dsh) o=$("$D" --dialect dsh -c 'println("pre")' 2>&1);;
    *) o=$("$D" --dialect $d -c 'echo pre' 2>&1);;
  esac
  [ "$o" = pre ] || { printf 'BAD\tpreflight %s: %s\n' "$d" "$o"; exit 1; }
done
# milliseconds from /proc/uptime (10 ms steps): BusyBox date has no %N, and without it the watchdog never fired
ms() { read -r u _ < /proc/uptime; us=${u%.*} uf=${u#*.}; echo $(( us * 1000 + ${uf#0} * 10 )); }
say() { printf '%s\n' "$*"; }
fail() { printf 'BAD\t%s\n' "$*"; bad=$((bad + 1)); }
# wait for pid $1 to end, at most $2 ms: 0 when it ended, 1 when the watchdog killed it
watch() { w0=$(ms); while kill -0 "$1" 2>/dev/null; do
    if [ $(( $(ms) - w0 )) -gt "$2" ]; then gkill "$1"; return 1; fi; sleep 0.01; done; return 0; }
# judge NAME HOOKCASE HUNG RC WANTRC OUT WANTOUT ELAPSED: a hook case under NEG=1 must hang; else exact rc and output.
# A case that cannot run here says SKIP and why (in-process strands that are processes on this host)
judge() { n=$1 hk=$2 hung=$3 rc=$4 wrc=$5 out=$6 wout=$7 el=$8
  case $out in SKIP*) say "skip $n (${out#SKIP })"; return;; esac
  if [ "$NEG" = 1 ]; then
    [ "$hk" = H ] || { say "skip $n (passes without the poll)"; return; }
    [ "$hung" = 1 ] && say "ok $n (hangs without the poll)" || fail "$n: ended without the poll: the case does not test it (rc=$rc)"
    return
  fi
  if [ "$hung" = 1 ]; then fail "$n: hung (killed after ${LIM} ms)"; return; fi
  [ "$rc" = "$wrc" ] || { fail "$n: status $rc, want $wrc (output: $out)"; return; }
  [ "$out" = "$wout" ] || { fail "$n: output '$out', want '$wout'"; return; }
  say "ok $n ${el}ms"
}
# sig NAME HOOKCASE SIG WANTRC WANTOUT CMD...: CMD runs in the background and touches ./ready from inside its loop;
# then SIG goes to it, timed from the send
sig() { n=$1 hk=$2 s=$3 wrc=$4 wout=$5; shift 5; rm -f ready out
  setsid "$@" > out 2>&1 & p=$! cur=$p
  t=0; while [ ! -e ready ] && [ $t -lt 500 ]; do sleep 0.01; t=$((t + 1)); done
  if [ ! -e ready ]; then gkill $p; { wait $p; } 2>/dev/null; gkill $p reaped; cur=; fail "$n: never ready: $(cat out)"; return; fi
  sleep 0.05; t0=$(ms); kill -s "$s" $p
  watch $p "$LIM"; hung=$?; { wait $p; } 2>/dev/null; rc=$?; el=$(( $(ms) - t0 )); gkill $p reaped; cur=
  judge "$n" "$hk" $hung $rc "$wrc" "$(tr '\n' ' ' < out | sed 's/ $//')" "$wout" $el
}
# self NAME HOOKCASE WANTRC WANTOUT CMD...: CMD signals itself (a strand of its own); timed from the start
self() { n=$1 hk=$2 wrc=$3 wout=$4; shift 4; rm -f ready out
  t0=$(ms); setsid "$@" > out 2>&1 & p=$! cur=$p
  watch $p "$LIM"; hung=$?; { wait $p; } 2>/dev/null; rc=$?; el=$(( $(ms) - t0 )); gkill $p reaped; cur=
  judge "$n" "$hk" $hung $rc "$wrc" "$(tr '\n' ' ' < out | sed 's/ $//')" "$wout" $el
}
# the watchdog itself, in this shell: a loop that ignores TERM, with a child in its group, is killed with the group
rm -f ready kid
setsid sh -c 'trap "" TERM; sleep 1000 & echo $! > kid; : > ready; while :; do :; done' > /dev/null 2>&1 & p=$! cur=$p
t=0; while [ ! -e ready ] && [ $t -lt 500 ]; do sleep 0.01; t=$((t + 1)); done
kill -s TERM $p; watch $p 300; hung=$?; { wait $p; } 2>/dev/null; gkill $p reaped; cur=; sleep 0.05
# (the child, orphaned, may stay a zombie a while where nothing reaps it soon: that is dead)
k=$(cat kid 2>/dev/null); st=$(while read -r a b _; do [ "$a" = State: ] && echo "$b"; done 2>/dev/null < "/proc/${k:-0}/status")
if [ $hung = 1 ] && [ -n "$k" ] && { [ -z "$st" ] || [ "$st" = Z ]; }; then say "ok watchdog"
else fail "watchdog: hung=$hung, child $k left ($st)"; fi
# the ready mark from inside a Lua loop's first turn (a forward jump only: the loop's own back edge is what is polled)
# vp.realtrap: TERM through the shell's signal path (a plain Lua session leaves it at the default, which kills at once)
MK='vp.realtrap(15, "c") local first = true local function mark() if first then first = false io.open("ready", "w"):close() end end'

# the main strand, sh and bash: the command path takes the signal too (not hook cases; they guard it for later work)
sig sh-term - TERM 143 "" "$D" --dialect sh -c ': > ready; while :; do :; done'
sig sh-arith - TERM 143 "" "$D" --dialect sh -c ': > ready; i=0; while true; do i=$((i+1)); done'
# (a background job of this script has INT ignored, and an ignored signal cannot be trapped; a runner may have PIPE
# ignored, and then a writer to a closed pipe never stops, in bash too: dfl.py puts both back)
cat > dfl.py <<'P'
import os, signal, sys
signal.signal(signal.SIGINT, signal.SIG_DFL)
signal.signal(signal.SIGPIPE, signal.SIG_DFL)
os.execv(sys.argv[1], sys.argv[1:])
P
DFL=""; command -v python3 > /dev/null && DFL="python3 -I dfl.py"
if [ -n "$DFL" ]; then
sig sh-int-trap - INT 3 "trapped" $DFL "$D" --dialect sh -c 'trap "echo trapped; exit 3" INT; : > ready; while :; do :; done'
else say "skip sh-int-trap (no python3)"; fi
sig sh-term-trap - TERM 4 "" "$D" --dialect sh -c 'trap "exit 4" TERM; : > ready; while :; do :; done'
sig bash-dparen - TERM 143 "" "$D" --dialect bash -c ': > ready; i=0; while :; do ((i++)); done'
sig sh-trap-loops - TERM 143 "" "$D" --dialect sh -c 'trap ": > ready; while :; do :; done" USR2; kill -USR2 $$; :'
# dialectsh's own timeout: the host's differs (BusyBox's ends 143)
self sh-timeout - 124 "" "$D" --dialect sh -c 'exec timeout 1 "$@"' sh "$D" --dialect sh -c 'while :; do :; done'
self sh-subshell - 0 "143" "$D" --dialect sh -c '( while :; do :; done ) & p=$!; sleep 0.2; kill $p; wait $p; echo $?'
self sh-bg-func - 0 "143" "$D" --dialect sh -c 'f() { while :; do :; done; }; f & sleep 0.2; kill $!; wait $!; echo $?'
# without python3 the runner's PIPE stays as it is: when ignored, the case cannot work
pign=$(while read -r k v; do [ "$k" = SigIgn: ] && echo "$v"; done < /proc/$$/status)
if [ -z "$DFL" ] && [ $(( 0x${pign:-0} & 0x1000 )) != 0 ]; then say "skip sh-pipe-head (PIPE ignored, no python3)"
else self sh-pipe-head - 0 "y" $DFL "$D" --dialect sh -c 'f() { while :; do echo y; done; }; f | head -1'; fi
sig sh-cmdsubst - TERM 143 "" "$D" --dialect sh -c 'f() { : > ready; while :; do :; done; }; x=$(f)'

# dialectsh script: no command in the loop, only the hook stops it
sig dsh-loop H TERM 143 "" "$D" --dialect dsh -c 'File("ready").writeText(""); while (true) {}'
sig dsh-fiber H TERM 143 "" "$D" --dialect dsh -c 'val a = async { File("ready").writeText(""); while (true) {} }; a.await()'
# the sandbox (level 3): its own count hook and budget take the signal; the poll never replaces that hook
sig dsh-untrusted3 - TERM 143 "x" "$D" --untrusted=3 --dialect dsh -c 'println("x"); File("ready").writeText(""); while (true) {}'
sig dsh-untrusted3-fiber - TERM 143 "" "$D" --untrusted=3 --dialect dsh -c 'val a = async { File("ready").writeText(""); while (true) {} }; a.await()'

# Lua, one poll site each (the mark is made once, before the loop or on its first turn only): a backward jump, a
# numeric for (integer, float), a generic for whose iterator and metamethod are C (no Lua function entry), a tail call,
# a vararg tail call, a busy loop in a resumed coroutine while its caller waits, a ping-pong of coroutines, a Lua
# callback that a C function calls (load's reader), a return through deep frames, a run of C calls
MK1='vp.realtrap(15, "c") io.open("ready", "w"):close()'
sig lua-jump H TERM 143 "" "$D" --dialect lua -c "$MK while true do if first then mark() end end"
sig lua-jump1 H TERM 143 "" "$D" --dialect lua -c "$MK1 while true do end"
sig lua-numfor H TERM 143 "" "$D" --dialect lua -c "$MK for i = 1, math.maxinteger do if first then mark() end end"
sig lua-floatfor H TERM 143 "" "$D" --dialect lua -c "$MK for i = 1.0, math.huge, 1.0 do if first then mark() end end"
sig lua-genfor H TERM 143 "" "$D" --dialect lua -c "$MK1 for i, v in ipairs(setmetatable({}, {__index = type})) do end"
sig lua-tail H TERM 143 "" "$D" --dialect lua -c "$MK1 local function f(n) return f(n + 1) end f(1)"
sig lua-vararg H TERM 143 "" "$D" --dialect lua -c "$MK1 local function v(...) return v(...) end v(1, 2)"
sig lua-coroutine H TERM 143 "" "$D" --dialect lua -c "$MK1 coroutine.wrap(function() while true do end end)()"
printf '%s\n' "$MK" > pingpong.lua
cat >> pingpong.lua <<'L'
local co = coroutine.wrap(function() while true do coroutine.yield() end end)
while true do if first then mark() end co() end
L
sig lua-pingpong H TERM 143 "" "$D" --dialect lua pingpong.lua
# (load catches the reader's error: the signal comes back as load's error value)
sig lua-callback H TERM 0 "sig 15" "$D" --dialect lua -c "$MK local f, e = load(function() mark() return \"  \" end) print(e.k .. \" \" .. e.n)"
sig lua-callback-vararg H TERM 0 "sig 15" "$D" --dialect lua -c "$MK local f, e = load(function(...) mark() return \"  \" end) print(e.k .. \" \" .. e.n)"
# the deepest of 50000 frames marks ready; TERM comes while they return, each frame running 2000 additions after its
# call (no jump, no call): it must act before the last returns ("escaped": it came only at the loop after)
{ echo 'vp.realtrap(15, "c")'; echo 'local function f(n)'
  echo '  if n == 0 then io.open("ready", "w"):close() return 0 end'
  echo '  local a = f(n - 1)'
  i=0; while [ $i -lt 100 ]; do echo '  a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1'
    echo '  a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1 a = a + 1'; i=$((i + 1)); done
  echo '  return a'; echo 'end'; echo 'f(50000) print("escaped") while true do end'; } > deep.lua
sig lua-deep-return H TERM 143 "" "$D" --dialect lua deep.lua
# a run of 200 C calls that do not look at signals (a plain find over 64 MiB): TERM acts after the call it came in
calls=$(i=0; while [ $i -lt 200 ]; do printf 's:find("y", 1, true) '; i=$((i + 1)); done)
sig lua-c-calls H TERM 143 "" "$D" --dialect lua -c "local s = ('x'):rep(1 << 26) $MK1 $calls print('escaped') while true do end"
# a signal error that pcall catches, and a trapped signal: the hook is cleared after either
pc='local ok, e = pcall(function() while true do end end) print(e.k .. " " .. e.n .. " " .. tostring(debug.gethook()))'
sig lua-pcall H TERM 0 "sig 15 nil" "$D" --dialect lua -c "$MK1 $pc"
cat > trapped.lua <<'L'
R.cur.traps[10] = "" vp.trapmask(10, true, false) vp.realtrap(10, "t")
local n, on = 0, __onsignal
__onsignal = function(s) if s == 10 then n = n + 1 end return on(s) end
io.open("ready", "w"):close()
while n == 0 do end
print(n .. " " .. tostring(debug.gethook()))
L
sig lua-trapped H USR1 0 "1 nil" "$D" --dialect lua trapped.lua
# a foreign hook (a count hook, a call hook) is never replaced, so it holds a pending TERM back; when it removes itself
# after 1 s, the poll delivers it: "true" says the foreign hook was still set then
for k in count call; do
  [ $k = count ] && set -- 'debug.sethook(h, "", 1000)' 'while true do end' || set -- 'debug.sethook(h, "c")' 'while true do g() end'
  cat > foreign.lua <<L
vp.realtrap(15, "c")
local t, off = vp.now() + 1, false
local function h() if vp.now() > t then off = true debug.sethook() end end
local function g() end
$1
io.open("ready", "w"):close()
local ok, e = pcall(function() $2 end)
print(tostring(off) .. " " .. e.k .. " " .. e.n .. " " .. tostring(debug.gethook()))
L
  sig lua-foreign-$k H TERM 0 "true sig 15 nil" "$D" --dialect lua foreign.lua
done
# the foreign hook removed with TERM pending: it acts at the C call's return (debug.sethook's), before the print, though
# Lua's frames still have the trap flag the hook left
fr='local t = vp.now() + 0.3 while vp.now() < t do end debug.sethook() print("escaped") while true do end'
sig lua-foreign-removed H TERM 143 "" "$D" --dialect lua -c "$MK1 debug.sethook(function() end, '', 1000) $fr"
# a finalizer runs with Lua's hooks off: TERM waits until it returns (its 0.4 s loop ends), then acts in the loop after
cat > gc.lua <<'L'
vp.realtrap(15, "c")
do setmetatable({}, {__gc = function() io.open("ready", "w"):close() local t = vp.now() + 0.4 while vp.now() < t do end print("gc done") end}) end
collectgarbage()
while true do end
L
sig lua-gc H TERM 143 "gc done" "$D" --dialect lua gc.lua
# masked: TERM waits while vp.mask is up (0.4 s of the loop), then acts in the plain loop after it
cat > masked.lua <<'L'
vp.realtrap(15, "c") vp.mask(1) io.open("ready", "w"):close()
local t = vp.now() + 0.4 while vp.now() < t do end
print("unmasked") vp.mask(0)
while true do end
L
sig lua-masked H TERM 143 "unmasked" "$D" --dialect lua masked.lua
# churn: a trapped USR1 every millisecond for 0.5 s while loops run (each one sets and clears the hook); the sum says
# the loops were not disturbed, "usr1" that the signals were taken; then TERM
cat > churn.lua <<'L'
vp.realtrap(15, "c") R.cur.traps[10] = "" vp.trapmask(10, true, false) vp.realtrap(10, "t")
local n, on = 0, __onsignal
__onsignal = function(s) if s == 10 then n = n + 1 end return on(s) end
local pid = select(2, vp.self())
local k = assert(vp.spawn("/bin/sh", {"sh", "-c", "while kill -USR1 " .. pid .. " 2>/dev/null; do sleep 0.001; done"}, vp.environ()))
local s, b, t = 0, 0, vp.now() + 0.5
while vp.now() < t do for i = 1, 100000 do s = s + i % 7 end b = b + 1 end
vp.kill(k, 15) repeat until vp.wait(k)
print((s == b * 300000 and "sum" or "bad sum") .. " " .. (n >= 3 and "usr1" or "few usr1 " .. n))
io.open("ready", "w"):close() while true do end
L
sig lua-churn H TERM 143 "sum usr1" "$D" --dialect lua churn.lua

# the sandbox's bridge: trusted code that the untrusted state calls (core/mod_usand.c run, as lib/rt/dsh3.lua uses it)
# loops in the trusted state while the untrusted one, with its own hook, waits in the call
cat > bridge.lua <<'L'
vp.realtrap(15, "c")
local function dispatch() io.open("ready", "w"):close() while true do end end
local prelude = "local bridge = ... return {go = function() return bridge('x') end}"
local ok, e = require("usand").run(dispatch, {[0] = 0}, {}, {}, {}, prelude, "go()", {}, "t", 1 << 26, 5)
print(tostring(ok) .. " " .. (type(e) == "table" and e.k or tostring(e)))
L
sig sandbox-bridge H TERM 0 "false sig" "$D" --dialect lua bridge.lua

# in-process strands: a Lua worker cancelled by vp.kill, with TERM, and with KILL while masked; the thread must end, not
# be left. The worker marks ready from inside (after its mask); the thread counts are taken once they settle
cat > strand.lua <<'L'
local sig, body = tonumber(os.getenv("SIG")), os.getenv("BODY")
local function tasks() for l in io.lines("/proc/self/status") do local n = l:match("^Threads:%s*(%d+)") if n then return tonumber(n) end end end
local function pid() local f = io.open("/proc/self/stat") local n = f:read("n") f:close() return n end
-- settled: the same count over 10 samples 10 ms apart (a strand that ended can still be counted a moment)
local function settled()
  local n, k, i = tasks(), 0, 0
  while k < 10 and i < 300 do vp.sleep(0.01) local m = tasks() if m == n then k = k + 1 else n, k = m, 0 end i = i + 1 end
  return n
end
local w = R.strand(R.cur, R.worker("local S = ... vp.sleep(5)"), nil, false) vp.kill(w, 15) repeat until vp.wait(w)
local base = settled()
local wk = "local S = ... local f = io.open('where', 'w') f:write(io.open('/proc/self/stat'):read('n')) f:close() "
local id = R.strand(R.cur, R.worker(wk .. body .. " io.open('ready', 'w'):close() while true do end"), nil, false)
local t = 0 while not io.open("ready") and t < 500 do vp.sleep(0.01) t = t + 1 end
if not io.open("ready") then print("worker never ready") vp.kill(id, 9) return end
if tonumber(io.open("where"):read("a")) ~= pid() then print("SKIP strands are processes here") vp.kill(id, 9) return end
vp.kill(id, sig)
local st repeat st = vp.wait(id) until st
print(st .. " " .. settled() - base)
L
rm -f where; self lua-strand-term H 0 "143 0" env SIG=15 BODY= "$D" --dialect lua strand.lua
rm -f where; self lua-strand-masked-kill H 0 "137 0" env SIG=9 BODY="vp.mask(1)" "$D" --dialect lua strand.lua
# a policy hook that loops on a utility's open: it runs in a state of its own, nested in the utility's strand (cat is a
# thread) and masked, so only KILL counts; the built-in timeout sends it, and the thread must end. The hook writes the
# process it runs in: it was entered, and in this process (else utilities are processes here)
echo x > f
cat > pol.lua <<'L'
R.cooperative = true R.events = {"exec", "open"}
local function here() local f = io.open("where", "w") f:write(io.open("/proc/self/stat"):read("n")) f:close() end
R.hooks[1] = function(S, ev) if ev.kind == "open" and ev.path == "f" then here() while true do end end end
L
cat > policy.sh <<'L'
n() { while read -r k v; do [ "$k" = Threads: ] && echo $v; done < /proc/$$/status; }
settle() { b=$(n) k=0 i=0; while [ $k -lt 10 ] && [ $i -lt 300 ]; do sleep 0.01; m=$(n)
  if [ $m = $b ]; then k=$((k+1)); else b=$m k=0; fi; i=$((i+1)); done; }
timeout -s KILL 0.05 sleep 1; settle; base=$b
rm -f where; timeout -s KILL 0.3 cat f; s=$?
[ -e where ] || { echo "hook never entered ($s)"; exit; }
[ "$(cat where)" = $$ ] || { echo "SKIP utilities are processes here"; exit; }
settle; echo $s $((b - base))
L
self policy-kill H 0 "137 0" env DSH_POLICY="$T/pol.lua" "$D" --dialect sh policy.sh
# a policy hook nested in a Lua strand (dgz.open asks it): TERM, masked while it runs (0.4 s), acts after it returns
echo x > g
cat > pol2.lua <<'L'
R.cooperative = true R.events = {"exec", "open"}
R.hooks[1] = function(S, ev)
  if ev.kind == "open" and ev.path == "g" then io.open("ready", "w"):close() local t = vp.now() + 0.4 while vp.now() < t do end end
end
L
nest='vp.realtrap(15, "c") require("dgz").open("g") print("back") while true do end'
sig policy-nested H TERM 143 "" env DSH_POLICY="$T/pol2.lua" "$D" --dialect lua -c "$nest"

if [ $bad = 0 ]; then echo "hookdemand: all passed"; else echo "hookdemand: $bad failed"; exit 1; fi
