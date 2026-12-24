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
mmsg() { echo "out of memory: untrusted code or code under a policy has $1 in all for its strands, commands and libraries (R.limits.memory in the policy)"; }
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

# a session at the edge of its account, in steps finer than what a strand needs to start (an abort in the middle of
# a result's copy; pipelines that ran under a limit and not under a larger one). A fixed environment, so the edge
# stays where it is
E="env -i PATH=/usr/bin:/bin LC_ALL=C DSH_TEST_LUA=1 DSH_POLICY=$T/e.lua ${DSH_NOUNSHARE:+DSH_NOUNSHARE=$DSH_NOUNSHARE}"
lim() { echo "R.cooperative=true R.limits={memory=$1} R.hooks[1]=function(S,ev) end" > e.lua; }
# no run crashes: each pipeline gives its result or is refused. Where strands are threads the refusal is the launch's
# (126). Where unshare is refused every stage is a process, which starts and then finds no memory for its state: it says
# so itself and ends with 125, a launch that failed as well. Such an end counts as a refusal only there, and only when a
# stage of the same pipeline has said so: its message comes before the pipeline's line, which is written when all stages
# have ended. Within 2 KB of the edge the process has its state, but no room for the code of a stage (the message is the
# runtime's then), or none to pass on how the stage ended (the error says so). Where SIGPIPE is ignored from the start,
# echo tells that the stage after it was refused
cat > mode.lua <<'L'
R.waitfor(R.cur, R.strand(R.cur, R.worker("local S, a = ...")))
vp.write(1, vp.nounshare() and "process" or "thread")
L
MODE=$($U "$D" --dialect lua mode.lua)
cat > pipe.dsh <<'E'
for (i in 1..6) {
  try { println("ok " + run { echo hi | cat | tr a-z A-Z }.text().trim()) }
  catch (e) { println("refused " + e.why + " " + e.status + ": " + e.message) }
}
E
cat > edge.awk <<'E'
/^strand: cannot create strand: out of memory: untrusted code or code under a policy has [0-9]+ bytes in all / {
  said = 1
  next
}
/^(strand|dialectsh): out of memory: untrusted code or code under a policy has [0-9]+ bytes in all / && mode == "process" {
  said = 1
  next
}
/^echo: echo: write error: Broken pipe$/ && sigpipe == "ignored" { next }
/^ok HI$/ || /^refused launch 126: .*out of memory: untrusted code or code under a policy has [0-9]+ bytes in all / {
  n++
  said = 0
  next
}
/^refused (launch|exit) 125: / && mode == "process" {
  n++
  if (!said && !/: not enough memory to pass the strand's result$/) print $0, "without the message of a refused stage"
  said = 0
  next
}
{ print }
END { if (n != 6) print n + 0, "of 6 pipelines told" }
E
SIGPIPE=$(sh -c 'kill -PIPE $$; echo ignored')
m=850000 n=0 odd=
while [ $m -le 1150000 ]; do lim $m; got=$($E timeout 20 "$D" --dialect dsh pipe.dsh 2>&1 </dev/null)
  odd=$odd$(printf '%s\n' "$got" | awk -v mode="$MODE" -v sigpipe="$SIGPIPE" -f edge.awk | head -2); n=$((n+1)); m=$((m+2000)); done
if [ -z "$odd" ]; then echo "ok edge-no-crash"; else echo "BAD edge-no-crash: in $n runs ($MODE): $odd"; bad=1; fi
# sh and bash there, in three ways, none of which depends on how busy the machine is:
# - two commands one after the other, each in a strand of its own: only one strand is there at a time, so what runs
#   under one limit runs under every larger one. Not one refusal above the first limit it ran under is allowed
# - a pipeline, whose stages may or may not be there at once: below the room for all of them any run may be refused, and
#   on a busy machine most are. How often is no fault. But a run gives its result or is refused in so many words: every
#   line names the limit, and nothing else is said, hangs or crashes
# - a pipeline whose stages are all there at once, with room for them (three of the largest, and some): it runs every
#   time
# prints what is wrong with a refused run, nothing if it is a refusal. Where SIGPIPE is ignored a stage tells that the
# one after it was refused; where strands are processes one may have no room to pass on how it ended, and says so
cat > refused.awk <<'E'
index($0, "out of memory: untrusted code or code under a policy has " lim " bytes in all for its strands, commands " \
  "and libraries (R.limits.memory in the policy)") { said = 1; next }
/: Broken pipe$/ && sigpipe == "ignored" { next }
/: not enough memory to pass the strand's result$/ && mode == "process" { said = 1; next }
/^$/ { next }
{ print "[" $0 "]" }
END {
  if (!said) print "no word of the limit"
  if (st !~ /^(0|2|125|126)$/) print "status " st
}
E
echo hi > hi
# try SCRIPT: one run under limit m; true when it gave its result, else why says what is wrong with the refusal
try() {
  lim $m; got=$($E timeout 20 "$D" --dialect $l -c "$1" 2>&1 </dev/null); st=$?; why=
  [ "$got/$st" = HI/0 ] && return
  why=$(printf '%s\n' "$got" | awk -v lim=$m -v st=$st -v mode="$MODE" -v sigpipe="$SIGPIPE" -f refused.awk | head -3)
  return 1
}
pipe='echo hi | cat | tr a-z A-Z' one='x=$(cat hi); x=$(tr a-z A-Z < hi); echo $x'
full='sleep 0.2 | sleep 0.2 | sleep 0.2; echo HI'
for d in sh:760000:1000000:3000000 bash:1840000:2140000:7500000; do IFS=: read -r l m to room <<E
$d
E
  first='' late='' odd='' n=0
  while [ $m -le $to ]; do
    if try "$one"; then first=${first:-$m}; elif [ -n "$first" ]; then late="$late $m"; fi
    odd=$odd${why:+" $m, one by one: $why"}
    try "$pipe" || n=$((n + 1))
    odd=$odd${why:+" $m, a pipeline: $why"}; m=$((m + 2500)); done
  for i in 0 1 2 3 4 5; do m=$((room + i * 100000)); try "$full" || odd="$odd $m, room for all: $got/$st"; done
  if [ -z "$first" ]; then odd="$odd ran under no limit"; elif [ -n "$late" ]; then odd="ran from $first, not at$late$odd"; fi
  if [ -z "$odd" ]; then echo "ok edge-$l (one by one from $first; pipelines refused: $n)"
  else echo "BAD edge-$l:" $(printf '%s\n' "$odd" | head -20); bad=1; fi
done
# the applet registry when its first read fails, the file not loaded or its chunk out of memory (both injected in place
# of the loader resolve.lua holds): each look fails, and the next one, the loader back, finds every row
cat > reg.lua <<'L'
local function holder(f, name, d)
  for i = 1, 60 do
    local n, v = debug.getupvalue(f, i)
    if not n then return nil end
    if n == name then return f, i, v end
    if type(v) == "function" and d > 0 then
      local g, k, w = holder(v, name, d - 1)
      if g then return g, k, w end
    end
  end
end
local f, i, real = holder(getmetatable(R.applets).__index, "libload", 2)
local asked = 0
local function look(with)
  debug.setupvalue(f, i, with)
  local ok, r = pcall(R.inproc, "cat")
  debug.setupvalue(f, i, real)
  return ok and "found " .. tostring(r) or "failed"
end
local a = look(function() asked = asked + 1 return nil, "not enough memory" end)
local b = look(function() asked = asked + 1 return function() error("not enough memory", 0) end end)
vp.write(1, table.concat({a, b, asked, tostring(R.inproc("cat")), tostring(R.inproc("wc")), tostring(R.inproc("nosuch"))}, " ") .. "\n")
L
c registry-retry "failed failed 2 true true false/0" $U "$D" --dialect lua reg.lua
# a stage that has started has the memory to launch its command, whatever room is left: the least room a stage's launch
# takes is looked for, then 60 KB over it are tried in 500 byte steps, each time with all the stage gives back after its
# start taken at once, as another strand would. A file loaded late, or a charge the launch did not make, ends it early
cat > stage.lua <<'L'
local S, sh, t = R.newstate({}), R.need("sh"), vp.membudget()
R.cur, R.softstrand = S, true
local function room() local lim, used = vp.memlimit() return lim - used end
local function launch(r)
  t:add(room() - r)
  local ok, id = pcall(R.launchfds, S, sh.STAGE, {}, {argv = {"sleep", "30"}, name = "sleep", rd = {}, unset = {}}, nil, true)
  if not ok then t:release() return "refused" end
  local till = vp.now() + 0.01
  while vp.now() < till do local f = room() if f > 0 then t:add(f) end end
  local st = vp.wait(id, true)
  local runs = st == nil or st < 0
  if runs then vp.kill(id, 9) vp.wait(id) end
  t:release()
  return runs and "runs" or "early"
end
local lo, hi = 100000, 3000000
while hi - lo > 500 do local m = (lo + hi) // 2 if launch(m) == "refused" then lo = m else hi = m end end
local n = {runs = 0, early = 0, refused = 0}
for r = hi, hi + 60000, 500 do local w = launch(r) n[w] = n[w] + 1 end
vp.write(1, "runs " .. n.runs .. " early " .. n.early .. " refused " .. n.refused .. "\n")
L
lim 8000000; c edge-stage "runs 121 early 0 refused 0/0" $E "$D" --dialect lua stage.lua
exit $bad
