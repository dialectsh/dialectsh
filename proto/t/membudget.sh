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
# echo tells that the stage after it was refused.
# A thread too may have its state and then no room to pass on how it ended: a refusal with 125, with those words only.
# That edge is 80 bytes wide (0.1.5: limits from 958980 to 959040, and there one pipeline in ten on a busy machine), so
# the steps meet it or not as a strand needs a few hundred bytes more or less to start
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
/^refused launch 125: [a-z]+: not enough memory to pass the strand's result$/ && mode == "thread" {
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
case_timeout="timeout 20"
[ "${2:-}" != --suite-timeout ] || case_timeout=
m=850000 n=0 odd=
while [ $m -le 1150000 ]; do lim $m; got=$($E $case_timeout "$D" --dialect dsh pipe.dsh 2>&1 </dev/null)
  odd=$odd$(printf '%s\n' "$got" | awk -v mode="$MODE" -v sigpipe="$SIGPIPE" -f edge.awk | head -2); n=$((n+1)); m=$((m+2000)); done
if [ -z "$odd" ]; then echo "ok edge-no-crash"; else echo "BAD edge-no-crash: in $n runs ($MODE): $odd"; bad=1; fi
# sh and bash there, in three ways, none of which depends on how busy the machine is:
# - two commands one after the other, each in a strand of its own: only one strand is there at a time, so what runs
#   under one limit runs under every larger one. Not one refusal above the first limit both ran under is allowed. The
#   two do not need the same (the same command needs some 100 bytes more where more of the script follows it), so there
#   are limits where one is refused and the other runs: the script shows which result is missing, and each missing one
#   must have its one message. One gap is allowed, within 32 KiB above the first limit: Lua's table of strings doubles
#   there, by that much. It goes on with the smaller one where the larger does not fit, so just where it begins to fit
#   the rest does not, which had run a little below. (To insist on the larger table would refuse, near every limit,
#   scripts with many strings that run now)
# - a pipeline, whose stages may or may not be there at once: below the room for all of them any run may be refused, and
#   on a busy machine most are. How often is no fault. But a run gives its result or is refused in so many words: every
#   line names the limit, and nothing else is said, hangs or crashes
# - a pipeline whose stages are all there at once, with room for them (three of the largest, and some): it runs every
#   time
# prints what is wrong with a refused run, nothing if it is a refusal. Where SIGPIPE is ignored a stage tells that the
# one after it was refused; where strands are processes one may have no room to pass on how it ended, and says so
cat > refused.awk <<'E'
index($0, "out of memory: untrusted code or code under a policy has " lim " bytes in all for its strands, commands " \
  "and libraries (R.limits.memory in the policy)") { said++; next }
/: Broken pipe$/ && sigpipe == "ignored" { next }
/: not enough memory to pass the strand's result$/ && mode == "process" { said++; next }
/^$/ { next }
/^<(hi)?><(HI)?>$/ && two { none = ($0 ~ /^<>/) + ($0 ~ /<>$/); shown = 1; next }
{ print "[" $0 "]" }
END {
  if (!said) print "no word of the limit"
  if (two && !shown && st == 0) print "no result line and status 0"
  if (shown && (said != none || st != 0)) print said + 0 " refusals told, " none " results missing, status " st
  if (st !~ /^(0|2|125|126)$/) print "status " st
}
E
echo hi > hi
# try SCRIPT [RESULT]: one run under limit m; true when it gave its result, else why says what is wrong with the refusal
try() {
  lim $m; got=$($E $case_timeout "$D" --dialect $l -c "$1" 2>&1 </dev/null); st=$?; why=
  [ "$got/$st" = "${2:-HI}/0" ] && return
  why=$(printf '%s\n' "$got" | awk -v lim=$m -v st=$st -v mode="$MODE" -v sigpipe="$SIGPIPE" -v two="${2:-}" \
    -f refused.awk | head -3)
  return 1
}
pipe='echo hi | cat | tr a-z A-Z' one='x=$(cat hi); y=$(tr a-z A-Z < hi); echo "<$x><$y>"' both='<hi><HI>'
full='sleep 0.2 | sleep 0.2 | sleep 0.2; echo HI'
for d in sh:760000:1000000:3000000 bash:1450000:2140000:7500000; do IFS=: read -r l m to room <<E
$d
E
  first='' late='' odd='' n=0
  while [ $m -le $to ]; do
    if try "$one" "$both"; then first=${first:-$m}
    elif [ -n "$first" ] && [ $m -gt $((first + 32768)) ]; then late="$late $m"; fi
    odd=$odd${why:+" $m, one by one: $why"}
    try "$pipe" || n=$((n + 1))
    odd=$odd${why:+" $m, a pipeline: $why"}; m=$((m + 2500)); done
  for i in 0 1 2 3 4 5; do m=$((room + i * 100000)); try "$full" || odd="$odd $m, room for all: $got/$st"; done
  if [ -z "$first" ]; then odd="$odd ran under no limit"; elif [ -n "$late" ]; then odd="ran from $first, not at$late$odd"; fi
  if [ -z "$odd" ]; then echo "ok edge-$l (one by one from $first; pipelines refused: $n)"
  else echo "BAD edge-$l:" $(printf '%s\n' "$odd" | head -20); bad=1; fi
done
# bash's parser is loaded by what needs it, so it may find no memory in the middle of a strand's work. Each form gives
# all it should, or says that the memory is out and fails; and no clean-up set with trap is lost once work has begun.
# NAME|DIALECT|FROM|RESULT|SCRIPT, the result's lines joined with /; under limits from FROM on, and one with room for all
cat > forms <<'E'
sh-ps4|sh|700000|+3 echo hi/hi/=0|PS4='+$((1+2)) '; (set -x; echo hi); echo "=$?"
sh-trap|sh|700000|work/clean/=0|(trap 'echo clean' EXIT; echo work); echo "=$?"
trap|bash|1500000|work/clean/=0|(trap 'echo clean' EXIT; echo work); echo "=$?"
trap-csub|bash|1500000|work/clean/=0|x=$(trap 'echo clean' EXIT; echo work); s=$?; echo "$x"; echo "=$s"
trap-stage|bash|1500000|work/clean/=0|set -o pipefail; { trap 'echo clean' EXIT; echo work; } | cat; echo "=$?"
trap-job|bash|1500000|work/clean/=0|{ trap 'echo clean' EXIT; echo work; } & wait $!; echo "=$?"
trap-return|bash|1500000|in/ret/=0|f() { trap 'echo ret' RETURN; echo in; }; (f); echo "=$?"
trap-err|bash|1500000|err/on/=0|set -E; trap 'echo err' ERR; (false; echo on); echo "=$?"
trap-debug|bash|1500000|dbg/on/dbg/dbg/=0|set -T; trap 'echo dbg' DEBUG; (echo on); s=$?; trap - DEBUG; echo "=$s"
declare-a|bash|1500000|3/=0|(declare -a 'x=(1 2 3)'; echo ${#x[@]}); echo "=$?"
declare-A|bash|1500000|2/=0|(declare -A 'x=([a]=1 [b]=2)'; echo ${#x[@]}); echo "=$?"
readonly-a|bash|1500000|3/=0|(readonly -a 'x=(1 2 3)'; echo ${#x[@]}); echo "=$?"
declare-text|bash|1500000|3/=0|(declare -a x; declare x='(1 2 3)'; echo ${#x[@]}); echo "=$?"
prompt|bash|1500000|3/=0|x='$((1+2))'; (echo "${x@P}"); echo "=$?"
ps4|bash|1500000|+3 echo hi/hi/=0|PS4='+$((1+2)) '; (set -x; echo hi); echo "=$?"
E
# (a script that ends itself with the refusal shows no line with =)
cat > forms.awk <<'E'
index($0, "out of memory: untrusted code or code under a policy has " lim " bytes in all") { said = 1; next }
/^=/ { status = substr($0, 2) }
$0 == "work" { work = 1 }
$0 == "clean" { clean = 1 }
END {
  if (status == "") status = st
  if (!said) print "not told"
  if (status == 0) print "status 0"
  if (work && !clean) print "the clean-up is lost"
}
E
while IFS='|' read -r name l from want script; do
  odd='' got='' st=''
  for m in $(seq $from 25000 $((from + 800000))) 7500000; do
    lim $m; got=$($E $case_timeout "$D" --dialect $l -c "$script" 2>&1 </dev/null); st=$?
    [ "$(printf '%s' "$got" | tr '\n' /)/$st" != "$want/0" ] || { got=''; continue; }
    odd=$odd$(printf '%s\n' "$got" | awk -v lim=$m -v st=$st -f forms.awk | sed "s/^/ $m: /"); done
  [ -z "$got" ] || odd="$odd not with room for all: $got"
  if [ -z "$odd" ]; then echo "ok edge-form-$name"; else echo "BAD edge-form-$name:" $odd; bad=1; fi
done < forms
# ENV of an interactive sh that finds no memory (injected): an error of the shell, not a file left out without a word.
# So is an arithmetic expression, which is not called an invalid one.
# And the room an EXIT trap holds until it runs (R.exitroom) is held no longer than there is one to run
cat > traproom.lua <<'L'
local function shell(vars)
  local N = R.envstate(R.cur, vars)
  N.dialect = "sh"
  return N
end
local word, N = R.word, shell({ENV = "$x"})
N.inter, N.script = true, "echo ran"
R.word = function() error("not enough memory", 0) end
local ok, e = pcall(R.main, N)
R.word = word
vp.write(1, "ENV: " .. tostring(ok) .. " " .. tostring(e) .. "\n")
local get = R.get
R.get = function() error("not enough memory", 0) end
ok, e = pcall(R.arith, N, "x + 1")
R.get = get
vp.write(1, "arithmetic: " .. tostring(ok) .. " " .. tostring(type(e) == "table" and e.m or e) .. "\n")
local function held(text)
  local S, cur = shell(), R.cur
  R.cur = S
  R.eval(S, text)
  local before = R.exitkeep and #R.exitkeep or 0
  R.runexit(S)
  R.cur = cur
  vp.write(1, before .. " " .. (R.exitkeep and #R.exitkeep or 0) .. ": " .. text .. "\n")
  R.exitkeep = nil
end
held("trap 'echo end' EXIT")
held("trap 'echo end' EXIT; trap - EXIT")
held("trap 'echo end' EXIT; trap 0")
held("trap 'echo end' EXIT; trap '' EXIT")
held("trap 'trap : EXIT' EXIT")
L
c trap-room "ENV: false not enough memory
arithmetic: false not enough memory
end
65536 0: trap 'echo end' EXIT
0 0: trap 'echo end' EXIT; trap - EXIT
0 0: trap 'echo end' EXIT; trap 0
0 0: trap 'echo end' EXIT; trap '' EXIT
65536 0: trap 'trap : EXIT' EXIT/0" $U "$D" --dialect lua traproom.lua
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
# start taken at once, as another strand would. A file loaded late, or a charge the launch did not make, ends it early.
# late: launches that found something of the stage before still charged. That one was killed and waited for, and ends only
# when its command has: were it not so, a launch would have more room than it was given as that comes back meanwhile, and
# the least room found would be too small
cat > stage.lua <<'L'
local S, sh, t = R.newstate({}), R.need("sh"), vp.membudget()
R.cur, R.softstrand = S, true
local function room() local lim, used = vp.memlimit() return lim - used end
local full, late = room(), 0
local function launch(r)
  if room() ~= full then late = late + 1 end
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
-- what a launch takes is the same whatever the launch before it came to: nothing of that one is in the new strand's state
local function least(before)
  local no, yes = hi - 4000, hi + 4000
  while yes - no > 1 do
    local m = (no + yes) // 2
    launch(before)
    if launch(m) == "refused" then no = m else yes = m end
  end
  return yes
end
local differ = least(3000000) - least(100000)
local n = {runs = 0, early = 0, refused = 0}
for r = hi, hi + 60000, 500 do
  local w = launch(r)
  n[w] = n[w] + 1
end
vp.write(1, "runs " .. n.runs .. " early " .. n.early .. " refused " .. n.refused .. " late " .. late .. " differ " .. differ .. "\n")
L
lim 8000000; c edge-stage "runs 121 early 0 refused 0 late 0 differ 0/0" $E "$D" --dialect lua stage.lua
# a stage whose command ends by itself, while all that comes free is taken at once as another strand would: its status and
# its output are the command's (125, 126 or 2 came instead, now and then without a word)
cat > ends.lua <<'L'
local S, sh, t = R.newstate({}), R.need("sh"), vp.membudget()
R.cur, R.softstrand = S, true
local function room() local lim, used = vp.memlimit() return lim - used end
local cases = {{0, "", "sleep", "0.01"}, {1, "", "false"}, {0, "hi\n", "echo", "hi"}, {1, "", "cat", "/nosuch"},
  {0, "x\n", "/bin/echo", "x"}, {3, "", "/bin/sh", "-c", "exit 3"}, {143, "", "/bin/sh", "-c", "kill $$"}}
local function all(fd)
  local o = ""
  for d in function() return vp.read(fd, 4096) end do
    if d == "" then break end
    o = o .. d
  end
  vp.close(fd)
  return o
end
local right, wrong = 0, {}
for i = 1, 12 do
  for _, c in ipairs(cases) do
    local r, w = vp.pipe()
    local null = vp.open("/dev/null", "w")
    t:add(room() - 1100000 - i * 3000)
    local id = R.launchfds(S, sh.STAGE, {[1] = w, [2] = null}, {argv = table.move(c, 3, #c, 1, {}), name = c[3], rd = {}, unset = {}}, nil, true)
    vp.close(w)
    vp.close(null)
    local st
    local till = vp.now() + 20
    repeat
      st = vp.wait(id, true)
      local f = room()
      if f > 0 then t:add(f) end
    until st and st >= 0 or vp.now() > till
    t:release()
    local out = all(r)
    if st == c[1] and out == c[2] then
      right = right + 1
    else
      wrong[#wrong + 1] = c[3] .. ": " .. tostring(st) .. " '" .. out .. "'"
    end
  end
end
vp.write(1, "right " .. right .. " " .. table.concat(wrong, ", ") .. "\n")
L
c edge-end "right 84 /0" $E "$D" --dialect lua ends.lua
# a Lua stack that grows for a call when the account is full of garbage: that is collected first (core/mkldo.lua)
cat > stack.lua <<'L'
local id = R.strand(R.cur, R.worker([[local S, a = ...
  local function room() local lim, used = vp.memlimit() return lim - used end
  local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
  local ran = 0
  for i = 1, 20 do
    collectgarbage() collectgarbage("stop")
    local co = coroutine.wrap(function() coroutine.yield() return deep(60 + i) end)
    co()
    while room() > 1500 do local s = ("x"):rep(room() > 60000 and 50000 or (room() - 1000) // 2) end
    local ok, r = pcall(co)
    if ok and r == 60 + i then ran = ran + 1 end
    collectgarbage("restart")
  end
  vp.write(1, "ran " .. ran .. "\n")]]))
R.waitfor(R.cur, id)
L
lim 3000000; c edge-stack "ran 20/0" $E "$D" --dialect lua stack.lua

# a table that is refused memory half-way: the list of the C library's glob it was made from is freed, 160 KiB each time
mkdir globs
(cd globs && awk 'BEGIN { for (i = 0; i < 3000; i++) print "file-with-a-longer-name-" i }' | xargs touch)
echo 'R.cooperative=true R.limits={memory=4194304} R.hooks[1]=function(S,ev) end' > p4.lua
cat > globs.lua <<'L'
local function resident()
  local f = io.open("/proc/self/statm")
  local s = f:read("a")
  f:close()
  return tonumber(s:match("%d+ (%d+)")) * 4
end
local work = [[local S, a = ...
  local keep, n = {}, 0
  for _, size in ipairs{100000, 20000} do
    while true do
      local ok, s = pcall(string.rep, "x", size - n % 7)
      if not ok then break end
      n = n + 1
      keep[n] = s
    end
  end
  local bad = 0
  for i = 1, 500 do
    if not pcall(vp.glob, "globs/*") then bad = bad + 1 end
  end
  keep = nil
  collectgarbage()
  vp.write(1, "refused " .. bad .. ", then " .. #vp.glob("globs/*") .. " paths\n")]]
local first
for i = 1, 3 do
  R.waitfor(R.cur, R.strand(R.cur, R.worker(work)))
  first = first or resident()
end
local more = resident() - first
vp.write(1, more < 40000 and "freed\n" or "kept " .. more .. " KiB\n")
L
c glob-refused "refused 500, then 3000 paths
refused 500, then 3000 paths
refused 500, then 3000 paths
freed/0" env DSH_POLICY="$T/p4.lua" "$D" --dialect lua globs.lua

# a glob that the C library had no memory for was a pattern without a match, status 0. The limits from too little for the
# shell to more than enough: every answer with status 0 is the whole one
mkdir many many/1 many/2
for d in 1 2; do (cd many/$d && awk 'BEGIN { for (i = 0; i < 20000; i++) print "file-with-a-longer-name-" i }' | xargs touch); done
# globs NAME DIALECT SCRIPT: SCRIPT prints 0 and the number of names
globs() {
  name=$1 dialect=$2 script=$3 wrong= kb=24000
  while [ $kb -le 44000 ]; do
    got=$( (ulimit -v $kb; exec timeout 60 "$D" --dialect "$dialect" -c "$script") 2>/dev/null </dev/null) && [ "$got" != "0 40000" ] &&
      wrong="$wrong $kb: '$got'"
    kb=$((kb + 1000))
  done
  got=$("$D" --dialect "$dialect" -c "$script" 2>&1 </dev/null)
  if [ -z "$wrong" ] && [ "$got" = "0 40000" ]; then echo "ok $name"; else echo "BAD $name: '$got',$wrong"; bad=1; fi
}
globs glob-nomem-bash bash 'x=(many/*/*); echo $? ${#x[@]}'
globs glob-nomem-globstar bash 'shopt -s globstar; x=(many/**/f*); echo $? ${#x[@]}'
globs glob-nomem-sh sh 'set -- many/*/*; echo $? $#'
globs glob-nomem-zsh zsh 'x=(many/*/*(N)); echo $? ${#x}'
globs glob-nomem-dsh dsh 'val x = glob("many/*/*"); println("0 ${x.size}")'
exit $bad
