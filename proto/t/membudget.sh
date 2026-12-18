#!/bin/sh
# SPDX-License-Identifier: MIT
# vp.membudget (budget tokens on the run account, core/vp.c) and R.proc (lib/rt/strands.lua): t/membudget.sh [dsh].
# V=-tsan (or another variant) tests build$V/dsh. Tokens charge the run account only from a state no account holds
# (the main state under a policy, as at level 2); every path gives back exactly what was charged. MIT
H=$(realpath "$(dirname "$0")/.."); D=${1:-$H/build${V:-}/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; cd "$T" || exit 1; bad=0
# a TSan build (V=-tsan) reads t/tsan.supp, as t/waitset.sh does: TSan keeps one descriptor table per process, and
# strands have private ones (vmain unshares CLONE_FILES), so the same number closed on one strand and read on another
# is two descriptors, not a race. Added to TSAN_OPTIONS unless it names suppressions itself
case ${V:-}/${TSAN_OPTIONS:-} in */*suppressions=*|/*) ;; *) TSAN_OPTIONS="${TSAN_OPTIONS:-} suppressions=$H/t/tsan.supp"; export TSAN_OPTIONS;; esac
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
c() { n=$1 want=$2; shift 2; got=$(timeout 60 "$@" 2>&1 </dev/null); st=$?; if [ "$got/$st" = "$want" ]; then echo "ok $n"; else echo "BAD $n: want '$want' got '$got/$st'"; bad=1; fi; }
mmsg() { echo "out of memory: untrusted code or code under a policy has $1 in all for its strands, commands and libraries, besides a level-3 script's own state (R.limits.memory in the policy)"; }
echo 'R.cooperative=true R.limits={memory=1048576} R.hooks[1]=function(S,ev) end' > p.lua
P="env DSH_POLICY=$T/p.lua"; U="env -u DSH_POLICY"
# print with spaces between values
cat > u.lua <<'L'
function print(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end vp.write(1, table.concat(t, " ") .. "\n") end
local function used() return select(2, vp.memlimit()) end
L

# trusted: no account, a token charges nothing
echo 'local t = vp.membudget() print(t:add(1 << 40), t:held(), used())' | cat u.lua - > trusted.lua
c trusted "true 0 0/0" $U "$D" --dialect lua trusted.lua

# under a policy the main state is charged by nobody: the token charges the run account
cat u.lua - > charge.lua <<'L'
local t = vp.membudget()
print(t:add(1000), used(), t:held(), vp.memheld())
print(t:add(-400), used(), t:held())
print(pcall(t.add, t, -601))
t:release() print(used(), t:held(), vp.memheld())
print(t:add(0), used())
L
c charge-release "true 1000 1000 1000
true 600 600
false membudget: add(-601) gives back more than the token holds (600)
0 0 0
true 0/0" $P "$D" --dialect lua charge.lua

# over the limit: the account's message, nothing charged; a size past any limit is refused as well
cat u.lua - > over.lua <<'L'
local t = vp.membudget()
print(t:add(1000))
print(t:add(2000000))
print(t:add(1 << 62))
print(used()) t:release() print(used())
L
c limit "true
nil $(mmsg "1 MiB")
nil $(mmsg "1 MiB")
1000
0/0" $P "$D" --dialect lua over.lua

# <close>, an error unwinding, the collector; a refusal collects first, so dead tokens do not refuse a live one
cat u.lua - > paths.lua <<'L'
do local x <close> = vp.membudget() x:add(4096) print("in", used()) end print("closed", used())
local ok, e = pcall(function() local x <close> = vp.membudget() x:add(4096) error("boom", 0) end) print(ok, e, used())
local function drop() local x = vp.membudget() x:add(100000) end
for i = 1, 10 do drop() end
local y = vp.membudget() print("after dead", y:add(600000), used() <= 1048576) y:release()
collectgarbage() print("gc", used(), vp.memheld())
L
c close-error-gc "in 4096
closed 0
false boom 0
after dead true true
gc 0 0/0" $P "$D" --dialect lua paths.lua

# chunks dropped each round, their tokens in
# a weak side table, the collector stopped so only the refusal's own collection can give them back. Without it the 4th
# load is refused; with it every refusal frees all but the chunk still in `live`, so 20 loads end with two held
cat u.lua - > gcretry.lua <<'L'
local BUDGET = setmetatable({}, {__mode = "k"})
local function load() local chunk = {} local t, e = vp.membudget(300000) if not t then return nil, e end BUDGET[chunk] = t return chunk end
collectgarbage("stop")
local live
for i = 1, 20 do local c, e = load() if not c then print("failed at", i, e) break end live = c end
print("done", used(), vp.memheld())
live = nil collectgarbage() print("gc", used(), vp.memheld())
L
c gc-retry "done 600000 600000
gc 0 0/0" $P "$D" --dialect lua gcretry.lua

# a Table received from a strand into the main state (D13): the copier charges the receiving state with
# vp.membudget(n) (C: vp_membudget), a token kept beside the Table; charged here, nothing in an attached strand state
cat u.lua - > receive.lua <<'L'
local BUDGET = setmetatable({}, {__mode = "k"})
local id = R.strand(R.cur, R.worker("local S, a = ... local t = vp.membudget(50000) vp.write(1, 'strand held '..t:held()..' '..vp.memheld()..'\\n') return {1, 2, 3}"))
local st, got = R.waitfor(R.cur, id)
local rows = type(got) == "table" and got or {}
BUDGET[rows] = assert(vp.membudget(200000)) print("received", used())
print(vp.membudget(2000000))
print(pcall(vp.membudget, -1))
rows, got = nil, nil collectgarbage() print("dropped", used(), vp.memheld())
L
c receive "strand held 0 0
received 200000
nil $(mmsg "1 MiB")
false membudget(-1): a number of bytes, 0 or more
dropped 0 0/0" $P "$D" --dialect lua receive.lua

# a strand's state is charged whole (acct_lalloc): its tokens charge nothing more
cat u.lua - > strand.lua <<'L'
local id = R.strand(R.cur, R.worker("local S, a = ... local t = vp.membudget() t:add(50000) vp.write(1, 'held '..t:held()..'\\n')"))
R.waitfor(R.cur, id) print(used())
L
c strand-attached "held 0
0/0" $P "$D" --dialect lua strand.lua

# a pooled state: a trusted strand that turns untrusted runs unattached, so its tokens charge. Its end gives all back:
# the reset collects dead tokens, a state whose token is still live is closed; a signal unwinds through <close>
cat u.lua - > reset.lua <<'L'
local PRE = "local S, a = ... vp.untrusted(1) local function say(w) vp.write(1, w..' '..select(2, vp.memlimit())..'\\n') end "
local function run(src, sig)
  local id = R.strand(R.cur, R.worker(PRE .. src))
  if sig then vp.sleep(0.2) vp.kill(id, sig) end
  return R.waitfor(R.cur, id) end
print(run("local t = vp.membudget() t:add(70000) say('in') t = nil"), used())
print(run("KEEP = vp.membudget() KEEP:add(80000) say('in')"), used())
print(run("local t <close> = vp.membudget() t:add(90000) say('in') while true do end", 15), used())
print(run("T2 = vp.membudget() T2:add(90000) say('in') while true do end", 15), used())
print(run("say('next')"), used())
L
c reset-signal "in 70000
0 0
in 80000
0 0
in 90000
143 0
in 90000
143 0
next 0
0 0/0" $U "$D" --dialect lua reset.lua
c reset-signal-process "in 70000
0 0
in 80000
0 0
in 90000
143 0
in 90000
143 0
next 0
0 0/0" $U env DSH_NOUNSHARE=1 "$D" --dialect lua reset.lua

# threads: tokens on 8 strands at once, charged and given back against one account (TSan: V=-tsan)
cat u.lua - > threads.lua <<'L'
local W = "local S, a = ... vp.untrusted(1) local refused = 0 for i = 1, 3000 do local t <close> = vp.membudget() "
  .. "if not t:add(1 + (i * 7919) % 50000) then refused = refused + 1 end if i % 3 == 0 then t:add(-1 * (t:held() // 2)) end end "
  .. "local k = vp.membudget() k:add(1000) KEEP = k"
local ids = {} for i = 1, 8 do ids[i] = R.strand(R.cur, R.worker(W)) end
local st = 0 for i = 1, 8 do st = st + R.waitfor(R.cur, ids[i]) end
print(st, used())
L
c threads "0 0/0" $U "$D" --dialect lua threads.lua

# R.proc: stderr capped (the process is stopped, read raises), an input nobody reads ends without SIGPIPE, and a
# task waiting on a process through its scheduler's wait lets the other tasks run
cat u.lua - > proc.lua <<'L'
local S = R.cur
local function all(p) local t = {} while true do local d = p.read() if not d then break end t[#t + 1] = d end return table.concat(t) end
local p = R.proc(S, {argv = {"sh", "-c", "echo out; echo err >&2; exit 3"}, out = true, err = true})
local o = all(p) print("small", (o:gsub("\n", "")), (p.errbuf:gsub("\n", "")), p.finish(true))
local t0 = vp.now()
p = R.proc(S, {argv = {"sh", "-c", "head -c 300000 /dev/zero >&2; sleep 5"}, out = true, err = true, errmax = 100000})
local ok, e = pcall(all, p) print("cap", ok, e, vp.now() - t0 < 3, p.id == nil)
p = R.proc(S, {argv = {"sh", "-c", "head -c 300000 /dev/zero >&2"}, err = true})
all(p) p.finish(true) print("big", #p.errbuf)
local n, closed = 0, false
p = R.proc(S, {argv = {"head", "-c", "3"}, out = true, input = function() n = n + 1 if n > 2000 then return nil end return ("y"):rep(65536) end, inclose = function() closed = true end})
o = all(p) print("pipe", o, p.finish(true), closed, n < 2000, vp.pending(13))
local D = R.pure("dsched").new{waitset = vp.waitset, now = vp.now}
local ticks, got, done = 0, nil, false
D.spawn(function()
  local q = R.proc(S, {argv = {"sh", "-c", "sleep 0.3; echo hi; exit 4"}, out = true, wait = D.wait})
  got = all(q) .. q.finish(true) done = true end)
D.spawn(function() while not done do D.wait{ms = 20} ticks = ticks + 1 end end)
D.wait{test = function() return done end}
print("fiber", (got:gsub("\n", "")), ticks >= 5)
L
want="small out err 3 nil
cap false the command's error output is larger than 100000 bytes true true
big 300000
pipe yyy 0 true true 0
fiber hi4 true/0"
# (a TSan build: toybox utilities (head) leave by siglongjmp, which TSan cannot follow (GCC 16, glibc 2.44: "can't find
# longjmp buf", even in a 5-line program): the strand case is left out, the process case runs)
case ${V:-} in *tsan*) echo "skip proc (TSan cannot follow toybox's siglongjmp)";; *) c proc "$want" $U "$D" --dialect lua proc.lua;; esac
c proc-process "$want" $U env DSH_NOUNSHARE=1 "$D" --dialect lua proc.lua
exit $bad
