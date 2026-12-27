#!/bin/sh
# SPDX-License-Identifier: MIT
# dialectsh script with --untrusted alone, no policy (t/dsh/untrusted.sh has it under a policy; spec/10-dsh.md "Untrusted
# dialectsh"): how the mode is chosen, the refusal of the removed level 3, then the language. t/dsh/untrusted-flag.sh [dsh]
H=$(realpath "$(dirname "$0")/../.."); D=${1:-$H/build/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; T=$(mktemp -d); cd "$T" || exit 1; bad=0
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
# u NAME WANT [ARGS]: the script on stdin runs with $DF; WANT is a case pattern of the output (both streams, file name cut, lines joined)/status
DF=--untrusted
# call traces are left out (DSH_NOTRACE); uu NAME WANT keeps them
NT=1 VL= LIMIT=20
uu() { NT=; u "$@"; NT=1; }
# a release build has no lua dialect to refuse as trusted code: the name is unknown there (the session's own env is scrubbed, so DSH_TEST_LUA does not reach it)
LW='*trusted code*'; [ "$(env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(vp.libembedded()))' 2>/dev/null)" = true ] && LW="*unknown dialect 'lua'*"
u() {
  n=$1 want=$2
  shift 2
  cat > s.dsh
  got=$([ -z "$VL" ] || ulimit -v $VL; DSH_NOTRACE=$NT timeout $LIMIT "$D" $DF s.dsh "$@" 2>&1 </dev/null); st=$?
  got=$(printf %s "$got" | sed '/^  [ 0-9]* | /d')
  got=$(printf %s "$got" | sed 's,[^ ]*s\.dsh:,s:,g' | tr '\n\t' '  ')/$st
  case $got in
    $want) echo "ok $n";;
    *) echo "BAD $n: want '$want' got '$got'"; bad=1;;
  esac
}
# zu ZONE NAME WANT: u in the named zone, skipped where the system has no zone database for it (no tzdata)
zu() {
  tz=$1
  shift
  if [ -f "/usr/share/zoneinfo/$tz" ]; then TZ=$tz u "$@"
  else cat > /dev/null; echo "skip $1 (no /usr/share/zoneinfo/$tz: install tzdata)"; fi
}
# k NAME MS [SIG STATUS]: the script on stdin is ended by one signal (TERM) within MS milliseconds
. "$H/t/signals.sh"
k() {
  n=$1 want=$2 sig=${3:-TERM} wst=${4:-143}
  cat > s.dsh
  # Reset INT after the shell puts the command in the background.
  prefix=
  if [ "$sig" = INT ]; then
    have_signals "$n" || return 0
    prefix=$test_signals
  fi
  : > o
  $prefix "$D" $DF s.dsh </dev/null >o 2>&1 & p=$!
  sleep 0.6
  # (a script that says when it is ready may take longer to start on a busy machine: at most 10 s more)
  if grep -q 'println("ready")' s.dsh; then
    i=0
    until grep -q ready o || [ $i = 100 ]; do sleep 0.1; i=$((i + 1)); done
  fi
  t0=$(date +%s%N)
  kill -$sig $p
  ( sleep 6; kill -KILL $p 2>/dev/null ) & w=$!
  wait $p 2>/dev/null
  st=$?
  ms=$(( ($(date +%s%N)-t0)/1000000 ))
  kill $w 2>/dev/null
  if [ $st = $wst ] && [ $ms -lt $want ]; then
    echo "ok $n"
  else
    echo "BAD $n: status $st after $ms ms: $(head -c 200 o)"
    bad=1
  fi
}
cat > p.lua <<'E'
R.hooks[1] = function(S, ev) if ev.kind == "exec" and ev.name == "rm" then return {deny = true} end end
E
for v in 2 3 5; do { cat p.lua; echo "R.dshlevel = $v"; } > p$v.lua; done
echo plain > ok1

# whether the session is untrusted: job capture is refused there; children keep it, whatever the script exports
cat > probe.dsh <<'E'
try { run { true }.capture().start().wait(); println("free") } catch (e) { println(if (e.message.contains("an untrusted script")) "untrusted" else e.message) }
E
u flag 'untrusted/0' < probe.dsh
DF=--untrusted=2; u flag-2 'untrusted/0' < probe.dsh
DF="--untrusted --untrusted=2 --untrusted"; u flag-again 'untrusted/0' < probe.dsh
DF=; u no-flag 'free/0' < probe.dsh
export DSH_POLICY
DSH_POLICY=$T/p.lua; u policy-default 'untrusted/0' < probe.dsh
DSH_POLICY=$T/p2.lua; u policy-level2 'untrusted/0' < probe.dsh
DSH_POLICY=$T/p5.lua; u policy-bad '*R.dshlevel is 2 (or unset)*/125' < probe.dsh
DSH_POLICY=$T/p.lua; u policy-applies 's:1: rm: denied by policy/126' <<'E'
run { rm ok1 }
E
u task-policed 's:1: rm: denied by policy/126' <<'E'
task("default") { run { rm ok1 } }
E
u nested-policy 'untrusted/0' "$D" <<'E'
println(run { ${args[0]} probe.dsh })
E
unset DSH_POLICY; DF=--untrusted
u nested-run 'untrusted/0' "$D" <<'E'
println(run { ${args[0]} probe.dsh })
E
u nested-sh 'untrusted/0' "$D" <<'E'
println(sh(args[0]) { env -i "$1" probe.dsh })
E

# level 3 (a state of its own with a memory cap) was removed after 0.1.1: whatever asks for it is refused, in every
# language and through a nested dialectsh; nothing runs, and it is never taken as level 2
# g NAME WHAT STATUS CMD...: CMD says that WHAT was removed and names the way out, with STATUS; it does not run (ran)
g() {
  n=$1 what=$2 want=$3
  shift 3
  rm -f ran
  got=$(timeout 20 "$@" 2>&1 </dev/null); st=$?
  case $got in
    "$what (a separate, memory-capped state) was removed after 0.1.1; use "*"ulimit -v"*)
      [ $st = "$want" ] && [ ! -e ran ] && { echo "ok $n"; return; };;
  esac
  echo "BAD $n: status $st: $got; $(ls ran 2>&1)"
  bad=1
}
G3='dialectsh: --untrusted=3' E3='dialectsh: DSH_UNTRUSTED=3' P3='dialectsh: policy: R.dshlevel = 3'
ln -sf "$(realpath "$D")" dialectsh; X=$T/dialectsh
for n in sh bash zsh nu make just ninja task python; do
  g level3-$n "$G3" 2 "$X" --untrusted=3 --dialect $n -c 'touch ran'
  g level3-env-$n "$E3" 2 env DSH_UNTRUSTED=3 "$X" --dialect $n -c 'touch ran'
done
echo 'run { touch ran }' > ran.dsh; echo 'touch ran' > ran.sh
g level3-dsh "$G3" 2 "$X" --untrusted=3 -c 'run { touch ran }'
g level3-file "$G3" 2 "$X" --untrusted=3 ran.dsh
g level3-after-flag "$G3" 2 "$X" --untrusted --untrusted=3 ran.dsh
g level3-before-flag "$G3" 2 "$X" --untrusted=3 --untrusted ran.dsh
g level3-after-dialect "$G3" 2 "$X" --dialect sh --untrusted=3 ran.sh
g level3-check "$G3" 2 "$X" --check --untrusted=3 ran.dsh
g level3-old-name "$G3" 2 "$D" --untrusted=3 -c 'touch ran'
g level3-env "$E3" 2 env DSH_UNTRUSTED=3 "$X" ran.dsh
for n in sh nu; do
  ln -sf dialectsh dialectsh-$n
  g level3-own-$n "$G3" 2 "./dialectsh-$n" --untrusted=3 -c 'touch ran'
done
for n in sh bash make jq; do
  ln -sf dialectsh dialectsh-$n
  g level3-env-own-$n "$E3" 2 env DSH_UNTRUSTED=3 "./dialectsh-$n" ran.sh
done
printf '#!%s --untrusted=3\nrun { touch ran }\n' "$X" > sb.dsh; chmod +x sb.dsh
g level3-shebang "$G3" 2 ./sb.dsh
g level3-policy "$P3" 125 env DSH_POLICY="$T/p3.lua" "$X" ran.dsh
g level3-policy-sh "$P3" 125 env DSH_POLICY="$T/p3.lua" "$X" --dialect sh ran.sh
{ cat p3.lua; echo 'R.cooperative = true'; } > p3c.lua
g level3-policy-cooperative "$P3" 125 env DSH_POLICY="$T/p3c.lua" "$X" ran.dsh
# nested: from a trusted session, an untrusted one, and one under a cooperative policy (whose children get the session's
# own settings in place of what the script exports)
{ cat p.lua; echo 'R.cooperative = true'; } > pc.lua
cat > nest.sh <<'E'
"$1" --untrusted=3 ran.dsh; echo "$?"
./sb.dsh; echo "$?"
DSH_UNTRUSTED=3 "$1" ran.dsh; echo "$?"
env DSH_UNTRUSTED=3 "$1" ran.dsh; echo "$?"
/usr/bin/env -i DSH_UNTRUSTED=3 "$1" ran.dsh; echo "$?"
export DSH_UNTRUSTED=3; "$1" --dialect sh ran.sh; echo "$?"
E
for how in trusted untrusted cooperative; do
  rm -f ran
  case $how in
    trusted) set -- env -u DSH_POLICY;;
    untrusted) set -- env DSH_UNTRUSTED=1;;
    *) set -- env DSH_POLICY="$T/pc.lua";;
  esac
  got=$(timeout 30 "$@" "$X" --dialect sh nest.sh "$X" 2>&1 </dev/null)
  n=$(printf '%s\n' "$got" | grep -c 'was removed after 0.1.1; use ') m=$(printf '%s\n' "$got" | grep -c '^2$')
  if [ "$n/$m" = 6/6 ] && [ ! -e ran ]; then echo "ok level3-nested-$how"
  else echo "BAD level3-nested-$how: $got $(ls ran 2>&1)"; bad=1; fi
done
# a nested sh or bash gets the level its environment asks for, whether it runs as a process or would have run inside the
# shell that starts it (lib/rt/nestedshell.lua). probe.sh says which it is: untrusted code may make no hard link
cat > probe.sh <<'E'
rm -f hl; ln a hl 2>/dev/null || :
if [ -e hl ]; then echo trusted; else echo untrusted; fi
E
echo x > a; P='. ./probe.sh'; export P; mkdir -p nbin
for n in sh bash dialectsh-sh dialectsh-bash dialectsh-zsh; do ln -sf "$X" nbin/$n; done
# by-sh and by-bash name the system's shell in their #! line, for which ours stands in (lib/rt/shebang.lua). Where there is
# none, or it is BusyBox (Alpine: it runs as itself there, a program of the system's), they name our own link
for n in sh bash; do
  i=/bin/$n
  case $(readlink -f "$i") in */sh|*/bash|*/dash|*/ash) [ -x "$i" ] || i=$PWD/nbin/$n;; *) i=$PWD/nbin/$n;; esac
  printf '#!%s\n. ./probe.sh\n' "$i" > by-$n; chmod +x by-$n
done
printf '. ./probe.sh\n' > by-text; chmod +x by-text
# ne NAME VALUE COMMAND...: every line of the output is "untrusted" for 1 and 2, "trusted" for an empty one, else the
# binary's refusal, and the probe has not run. (A refused reader never reads: with SIGPIPE ignored, as a CI runner may
# start us, the echo that feeds it says so, which is no line of the probe's: 2>/dev/null on it)
ne() {
  row=nested-$1=$2 v=$2; shift 2; rm -f hl; case $v in 1|2) want=untrusted;; '') want=trusted;; *) want=refused;; esac
  got=$(V=$v timeout 20 "$@" 2>&1 </dev/null | sed "s/^dialectsh: DSH_UNTRUSTED=3 (a separate, memory-capped state) was removed.*/refused/
s/^dialectsh: DSH_UNTRUSTED must be 1 or 2 (or unset)\$/refused/" | sort -u)
  if [ "$got" = "$want" ]; then echo "ok $row"; else echo "BAD $row: want '$want' got '$got'"; bad=1; fi
}
cat > rows <<'E'
assigned:DSH_UNTRUSTED=$V @ -c "$P"
exported:export DSH_UNTRUSTED=$V; @ probe.sh
env:env DSH_UNTRUSTED=$V @ -c "$P"
exec:export DSH_UNTRUSTED=$V; exec @ -c "$P"
exec-subshell:export DSH_UNTRUSTED=$V; (exec @ -c "$P")
pipe-first:DSH_UNTRUSTED=$V @ -c "$P" | cat
pipe-stdin:echo "$P" 2>/dev/null | DSH_UNTRUSTED=$V @
job:DSH_UNTRUSTED=$V @ -c "$P" & wait
substitution:x=$(DSH_UNTRUSTED=$V @ -c "$P" 2>&1); echo "$x"
timeout:DSH_UNTRUSTED=$V timeout 9 @ -c "$P"; :
xargs:export DSH_UNTRUSTED=$V; echo probe.sh 2>/dev/null | xargs @
find:export DSH_UNTRUSTED=$V; find probe.sh -exec @ {} \;
nested:export DSH_UNTRUSTED=$V; (@ -c '@ probe.sh')
E
for v in 1 2 '' 3 7; do
  while IFS=: read -r n s; do
    # (every way in with 1 and 3; the other values by the first, and the names of the binary by it too)
    case $v:$n in 1:*|3:*|*:assigned) ;; *) continue;; esac
    case $n in assigned) paths='./nbin/sh ./nbin/bash ./nbin/dialectsh-sh ./nbin/dialectsh-bash ./nbin/dialectsh-zsh';;
      *) paths=./nbin/sh;; esac
    for in in sh bash; do
      for sh in sh $paths; do
        ne "$n-$in-${sh#./nbin/}" "$v" "./nbin/dialectsh-$in" -c "$(printf '%s\n' "$s" | sed "s,@,$sh,g")"
      done
      # (bash by name is ours where PATH leads to it)
      [ $in = sh ] || ne "$n-bash-by-name" "$v" "./nbin/dialectsh-bash" -c "PATH=\$PWD/nbin:\$PATH; $(printf '%s\n' "$s" | sed "s,@,bash,g")"
    done
  done < rows
  for in in sh bash; do
    for s in sh bash text; do ne "script-$s-$in" "$v" "./nbin/dialectsh-$in" -c "DSH_UNTRUSTED=\$V ./by-$s; :"
      ne "script-$s-$in-pipe" "$v" "./nbin/dialectsh-$in" -c "export DSH_UNTRUSTED=\$V; ./by-$s | cat"; done
    ne "awk-system-$in" "$v" "./nbin/dialectsh-$in" -c 'export DSH_UNTRUSTED=$V; awk "BEGIN { system(ENVIRON[\"P\"]) }"'
    ne "awk-environ-$in" "$v" "./nbin/dialectsh-$in" \
      -c 'awk "BEGIN { ENVIRON[\"DSH_UNTRUSTED\"] = ENVIRON[\"V\"]; system(ENVIRON[\"P\"]) }"'
  done
  printf 'export DSH_UNTRUSTED = %s\nall:\n\t@. ./probe.sh\n\t@sh probe.sh\n\t@./by-sh\n' "$v" > mk
  ne make "$v" sh -c '"$0" --dialect make -k -f mk 2>&1 | grep -v Error' "$X"
  ne make-line "$v" sh -c 'printf "all:\n\t@DSH_UNTRUSTED=$V sh probe.sh\n" > mk; "$0" --dialect make -f mk 2>&1 | grep -v Error' "$X"
  ne nu "$v" "$X" --dialect nu -c '$env.DSH_UNTRUSTED = $env.V; ^sh probe.sh'
  ne zsh "$v" ./nbin/dialectsh-zsh -c 'export DSH_UNTRUSTED=$V; sh probe.sh; ./by-sh'
  cat > ne.dsh <<'E'
val v = args[0]
try { run { DSH_UNTRUSTED=$v sh probe.sh } } catch (e) { }
env["DSH_UNTRUSTED"] = v
try { run { sh probe.sh } } catch (e) { }
try { run { ./by-sh | cat } } catch (e) { }
E
  ne script "$v" "$X" ne.dsh "$v"
  # an untrusted session stays so, whatever the script asks for
  if [ -z "$v" ]; then
    got=$("$X" --untrusted --dialect sh -c 'export DSH_UNTRUSTED=; sh probe.sh; ./nbin/sh probe.sh
      unset DSH_UNTRUSTED; sh probe.sh; env -i ./nbin/bash probe.sh' 2>&1 | sort -u)
    if [ "$got" = untrusted ]; then echo "ok nested-never-looser"; else echo "BAD nested-never-looser: $got"; bad=1; fi
  else ne "in-untrusted" "$v" "$X" --untrusted --dialect sh -c 'export DSH_UNTRUSTED=$V; sh probe.sh; ./nbin/sh probe.sh; ./by-sh'; fi
done
u no-lua "$LW" "$D" <<'E'
run { ${args[0]} --dialect lua -c "print(vp)" }
E

# memory: the script's own values are limited from outside (ulimit -v); running out is an error of the script, and the
# shell goes on. Filling 1.2 GB takes at most 4 s on an idle machine (memory-map), but these cases do far more than the
# others, and a small machine runs other suites beside them: they have a minute
v() {
  if [ "$NOV" ]; then cat > /dev/null; echo "skip $1 (no start under ulimit -v: ASan)"; return; fi
  VL=1200000 LIMIT=60; u "$@"; VL= LIMIT=20
}
NOV=; (ulimit -v 1200000; "$D" --untrusted --dialect dsh -c 'println(1)') > /dev/null 2>&1 || NOV=1
NOMEM='not enough memory: a value grew past what the process may allocate (its address space limit, ulimit -v)'
v memory-string "start s: $NOMEM/1" <<'E'
println("start")
var s = "x"
while (true) s = s + s
E
v memory-list "s: $NOMEM/1" <<'E'
val l = []
while (true) l.add("x".repeat(20000) + l.size)
E
# (memory-list took 15 s with musl, and more than its minute on a busy machine: a repeated string was one memcpy for each
# copy. Many small copies are compared with few large ones, the best of 7: they took 15 times as long with glibc, 40 to
# 60 times with musl, and now about as long)
cat > rep.lua <<'E'
local function best(unit, n)
  local least = math.huge
  for _ = 1, 7 do
    local t = os.clock()
    for _ = 1, 200 do unit:rep(n) end
    least = math.min(least, os.clock() - t)
  end
  return least
end
local small, large = best("x", 20000), best(("x"):rep(1000), 20)
print(small < 8 * large and "ok" or "slow: " .. small .. " s, " .. large .. " s with large ones")
local function joined(s, n, sep)
  local t = {}
  for i = 1, n do t[i] = s end
  return table.concat(t, sep)
end
for _, s in ipairs {"", "a", "ab", "abc", "0123456789abcdef!"} do
  for _, sep in ipairs {"", ",", "<>", "a separator longer than the string"} do
    for n = 0, 70 do
      if s:rep(n, sep) ~= joined(s, n, sep) then print("wrong", s, n, sep) end
    end
  end
end
print(pcall(string.rep, "x", 1 << 62, "yyy"))
E
got=$("$D" --dialect lua rep.lua 2>&1 | tr '\n\t' '  ')
if [ "$got" = 'ok false resulting string too large ' ]; then echo "ok repeat"; else echo "BAD repeat: $got"; bad=1; fi
v memory-map 's: not enough memory*/1' <<'E'
val m = [:]
var i = 0
while (true) { m[i] = i; i += 1 }
E
v memory-caught 'caught not enough memory still 1/0' <<'E'
try { var s = "x"; while (true) s = s + s } catch (e) { println("caught", e) }
println(run { echo still }, sql { select 1 as x }[0].x)
E
v memory-task "s: $NOMEM/1" <<'E'
task("default") {
  var s = "y"
  while (true) s = s + s
}
E
printf 'var s = "x"\nwhile (true) s = s + s\n' > big.dsh
v memory-nested "*big.dsh: $NOMEM outer 1/0" "$D" <<'E'
try { run { ${args[0]} big.dsh } } catch (e) { println("outer", e.status) }
E
u memory-sql 'caught*/0' <<'E'
try { val rows = sql { with recursive c(x) as (select 1 union all select x + 1 from c limit 20000000)
  select x, 'some text to fill memory' as t from c } } catch (e) { println("caught", e) }
E

# nothing of the runtime is reachable: values come over as copies, objects as handles that answer from the allow-list
u copies 'hi  x 3 1/0' <<'E'
val r = run { echo hi }.result()
r.stdout = "x"
val g = glob("ok*")
g.add("more")
println(run { echo hi }.result().stdout, r.stdout, glob("ok*").size + g.size, sql { select 1 as x }[0].x)
E
u handles 'env sqlite database :memory: a+ job true true true/0' <<'E'
val db = sqlite.memory()
val j = run { true }.start()
println(env, sqlite, db, re { a+ }, j, db === db, env === env, re { a } === re { a })
j.wait()
E
u failure-handle '1 s:1: false: exit status 1 caught/0' <<'E'
try { run { false } } catch (e) { println(e.status, e); try { println(e.h) } catch (e2) { println("caught") } }
E
u json-fn '*a function cannot be JSON/0' <<'E'
try { println(jq([f: { 1 }]) { . }) } catch (e) { println("caught", e) }
E
u parse-json '\[a: \[1, 2\]\] true/0' <<'E'
val v = """{"a": [1, 2]}""".parseJson()
println(v, v.toJson() == """{"a":[1,2]}""")
E

# callbacks: the runtime calls the script's functions
u re-lambda 'a<1>b<22> xyz/0' <<'E'
println(re { (\d+) }.replace("a1b22") { "<" + it.groups[1] + ">" }, re { [a-c] }.replace("abc") { m -> "xyz"[m.start] })
E
u task-callbacks 'A 2 aBc s:1: a number has no method *nope*/1' <<'E'
fun f(x) = x.nope()
task("a") { println(run { echo A }, sql { select 2 as x }[0].x) }
task("b") { println(re { b }.replace("abc") { it.value.uppercase() }) }
task("default", deps = ["a", "b"]) { f(1) }
E
u tests 'ok one BAD two: \[a: 1\] BAD three: s:3: false: exit status 1 BAD four: s:4: assertion failed: no BAD: 4 tests, 3 failed/1' test <<'E'
test("one") { assert(1 == 1) }
test("two") { throw [a: 1] }
test("three") { run { false } }
test("four") { assert(1 == 2, "no") }
E
# async tasks in test bodies
u fiber-in-test 'ok one 20000 ok two BAD three: s:5: false: exit status 1 4 ok four BAD: 4 tests, 1 failed/1' test <<'E'
test("one") { val a = async { jq([1]) { length } }
  assert(a.await() == [1]) }
test("two") { var l = []; repeat(20000) { l.add("x" + it) }; println(l.size) }
test("three") {
  run { false } }
test("four") { val a = async { sleep(0.01); 4 }; println(a.await()) }
E
u task-throw 's:1: \[a: 1\]/1' <<'E'
task("default") { throw [a: 1] }
E
u task-exit 'x ran/4' <<'E'
task("x") { println("x ran") }
task("default", deps = ["x"]) { exit(4) }
E
u task-failure 's:1: false: exit status 1/1' <<'E'
task("default") { run { false } }
E
u task-nested 'in 42 \[2, 4\]/0' <<'E'
val hooks = [f: { x -> x * 2 }]
task("default") { println(sh { echo in }, hooks.f(21), [1, 2].map { hooks.f(it) }) }
E
u watch 'changed \[w1.txt\] done/0' <<'E'
val j = sh { sleep 0.4; echo x > w1.txt }.start()
watch(["w*.txt"]) { ch -> println("changed", ch); false }
j.wait()
println("done")
E
u streams '1 a b \[p, q\] 3/0' <<'E'
for (row in sql { select 1 as a union all select 2 }) { println(row.a); break }
for (line in run { printf 'a\nb\nc\n' }) { println(line); if (line == "b") break }
println(run { printf 'p\nq\n' }.lines(), sql { select 1 union all select 2 union all select 3 }.size)
E
u make-task 'from make/0' m <<'E'
make {
  x:
  	@echo from make
}
task("m", deps = ["x"]) { }
E

# cancellation: a signal ends loops in the script, in its callbacks and in the runtime's work for it.
k loop 1000 <<'E'
while (true) { }
E
k int-loop 1000 INT 130 <<'E'
while (true) { }
E
k task-loop 1000 <<'E'
task("default") { while (true) { } }
E
k sql-callback-loop 1000 <<'E'
val db = sqlite.memory()
db.function("spin", 0) { while (true) { } }
sql(db) { select spin() }
E
k task-command 1500 <<'E'
task("default") { while (true) { try { run { sleep 5 } } catch (e) { } } }
E
DF=--untrusted
# a record keeps its declaration (equality) and its var fields out of a lambda the runtime called
u record-thrown "P(x=1, y=2) true P(x=1, y=3) s:6: P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …)/1" <<'E'
data class P(val x, var y)
try { re { a }.replace("a") { throw P(1, 2) } } catch (v) {
println(v, v == P(1, 2))
v.y = 3
println(v)
v.x = 1 }
E
# a stepped range keeps its step
u range-step-thrown "10 downTo 0 step 4 \\[10, 6, 2] 3/0" <<'E'
try { re { a }.replace("a") { throw 10 downTo 0 step 4 } } catch (v) { println(v, v.toList(), v.size) }
E
# try as a value
u try-value "-1 hi/0" <<'E'
println(try { "x".toInt() } catch (e) { -1 }, try { run { echo hi } } catch (e) { "no" })
E
# a stack overflow names the line where the stack ran out
u overflow-line "start s:2: too many nested calls (stack overflow); does a function call itself without end?/1" <<'E'
println("start")
fun f(n) = f(n + 1) + 1
println(f(0))
E
# exit passes try and runs finally; a thrown false is caught
u exit-runs-finally "caught false fin/3" <<'E'
try { throw false } catch (e) { println("caught", e) }
try { exit(3) } finally { println("fin") }
E
# toRegex
u to-regex "true 2/0" <<'E'
println("a.c".toRegex().matches("abc"), "E|W".toRegex().findAll("E x W").size)
E
# list edits
u list-edit "\\[5, 1, 2] <1>-<2> \\[a: 1, b: 2]/0" <<'E'
val l = [1, 2]
l.add(0, 5)
println(l, [1, 2].joinToString("-") { "<$it>" }, [b: 2, a: 1].toSortedMap())
E
# method arity
u arity "contains takes one argument, not 2/0" <<'E'
try { println("abc".contains("B", true)) } catch (e) { println(e.message) }
E
# onExit runs untrusted too
u onexit 'before x/0' <<'E'
println("before")
onExit { println("x") }
E
# exact numbers and the boundaries where they leave the language (spec/10-dsh.md "Numbers"); exact comparison, wide sums
u numbers-exact-compare 'true 1 false 3000000000000000000/0' <<'E'
val x = 1 / 1073741824
println(x.toString().toRational() === x, "10000000000000000000/10000000000000000000".toRational(), 9007199254740993 == 9007199254740993.toDouble(), [3000000000000000000, 3000000000000000000].average())
E
u exact-boundaries '0.5 1/3 0.25 \[0.25\] true sql: the fraction 1/3 has no decimal form, so it cannot be a'\
' parameter (SQLite has integers and REAL); write x.decimal(n), x.toDouble(), or x.toString() for TEXT 1/3 has a'\
' fraction part, so it is not a command argument (an exact number, as ?/? gives, is not turned into a decimal'\
' quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or "%.2f".format(x); for an integer'\
' a.floorDiv(b) or x.roundToInt() toJson: 1/3 has no decimal form; round it: x.decimal(n), or x.toDouble() ok/0' <<'E'
val h = 1 / 2
val t = 1 / 3
sleep(1 / 100)
println(h, t.toString(), run { echo ${(h * h).toDouble()} }, [h * h].toJson().parseJson(), sql { select ${h.toDouble()} as x }[0].x == h)
try { sql { select ${t} } } catch (e) { println(e.message) }
try { run { echo $t } } catch (e) { println(e.message) }
try { [t].toJson() } catch (e) { println(e.message) }
println("ok")
E

# a wide fraction (a box) stays canonical
u exact-wide '100.017117585 true true \[100.017117585: x\] true 100/0' <<'E'
val kg = 220.5 * 0.45359237
val m = [:]
m[kg] = "x"
sleep(1 / 4611686018427387903)
println(kg, sql { select 1 as one }[0].one == 1, [kg].toJson().parseJson()[0] is Rational, m, m.keys[0] === kg, run { echo ${kg.roundToInt()} }.text())
E

# the Int edges and wide Rationals: SQL rows, JSON, keys, sorting
u int64 'true true 4611686018427387904 9223372036854775807 9223372036854775807 \[-9223372036854775808,'\
' 4611686018427387904, 9223372036854775807\] true w t m 2 \[-9223372036854775808, -0.5, 1/3,'\
' 9223372036854775807/9223372036854775806, 4611686018427387904, 9223372036854775807\] \[9223372036854775807, 1/3,'\
' -0.5, -9223372036854775808\] 2 x-9223372036854775808 4611686018427387904 \[-9223372036854775808,'\
' -9223372036854775807, -9223372036854775806\] \[9223372036854775805, 9223372036854775806, 9223372036854775807\]'\
' a b 2 true false/0' <<'E'
val m = -9223372036854775807 - 1
val r = sql { select ${m} as a, 4611686018427387904 as b, 9223372036854775807 as c, ${9223372036854775807} as d }[0]
println(r.a == m, r.a is Int, r.b, r.c, r.d)
println([m, 4611686018427387904, 9223372036854775807].toJson().parseJson(), "[-9223372036854775808]".parseJson()[0] == m)
val w = 9223372036854775807 / 9223372036854775806
val k = [(w): "w", (1 / 3): "t", (m): "m"]
println(k[9223372036854775807 / 9223372036854775806], k[2 / 6], k[m], [w, 1 / 3, 2 / 6, w].distinct().size)
println([1 / 3, m, 9223372036854775807, -1 / 2, 4611686018427387904, w].sorted().map { it.toString() })
println([1 / 3, m, 9223372036854775807, -1 / 2].sortedDescending().map { it.toString() }, [9.2233720368547758e18.toDouble(), 9223372036854775807].distinct().size)
println(run { echo x${m} ${4611686018427387904} }.text(), (m..m + 2).toList(), (9223372036854775805..9223372036854775807).toList())
val dk = [(4611686018427387904.toDouble()): "a", (m.toDouble()): "b"]
println(dk[4611686018427387904], dk[m], [m.toDouble(), m, 4611686018427387904, 4611686018427387904.toDouble()].distinct().size, m.toDouble() == m, 9223372036854775807.toDouble() == 9223372036854775807)
E

# a SQL row knows its columns
u row-cols "5 the row has no column 'totl' (it has total); r\\[\"totl\"\\] gives null for a column that may be missing/0" <<'E'
val db = sqlite.memory()
val r = sql(db) { select 5 as total }[0]
println(r.total)
try { println(r.totl) } catch (e) { println(e.message) }
E

# named groups are a record
u re-named "2026 null Groups has no property 'x'; the pattern names y, d 11/2026/0" <<'E'
val m = re { (?<y>\d{4})(-(?<d>\d\d))? }.find("2026")
println(m.named.y, m.named.d)
try { m.named.x } catch (e) { println(e.message) }
println(re { (?<y>\d{4})-(?<m>\d\d) }.replace("2026-11") { "${it.named.m}/${it.named.y}" })
E
# dates
u dates "2026-11-29T09:15:00.125Z true 25/0" <<'E'
println("2026-11-29T10:15:00.125+01:00".toEpoch().utcText(), now() > 1764000000, now().floorDiv(1).localText().length)
E
# CSV rows are strict
u csv "Ann 2 the row has no column 'x' (it has name, n); r\\[\"x\"\\] gives null for a column that may be missing/0" <<'E'
val r = "name,n\nAnn,2\n".parseCsv()
println(r[0].name, r[0].n)
try { r[0].x } catch (e) { println(e.message) }
E
# a captured job is refused
u job-capture "s:1: .capture() is not available to an untrusted script yet (its files would grow outside the"\
" policy); read the output as it comes: for (line in run { … }), or wait for it: run { … }.result()/1" <<'E'
val a = run { sh -c "echo one; echo warn >&2" }.capture().start()
println(a.text())
E
u text-eq-number "'==' compares the text \"0\" with the number 0*/0" <<'E'
val rows = "qty\n0\n".parseCsv()
try { rows.filter { it.qty == 0 } } catch (e) { println(e.message) }
E
zu Europe/Berlin dates-local "2026-10-25T00:30:00Z 2026-03-29T00:30:00Z 1970-01-01T01:00:00+01:00 CET/0" <<'E'
println("2026-10-25 02:30:00".toEpochLocal("earlier").utcText(), "29/Mar/2026:01:30:00 +0100".toEpoch("%d/%b/%Y:%H:%M:%S %z").utcText(), 0.offsetText("+01:00"), 0.localText("%Z"))
E
u dash-maybe "<a><b><--v>/0" <<'E'
var flag: String? = null
run { printf '<%s>' a --${flag?} b }
flag = "v"
run { printf '<%s>' --${flag?} }
E
u it-no-argument "s:2: this lambda uses it, but was called with no argument*/1" <<'E'
fun twice(f) { f(); f() }
["a"].forEach { twice { println("item $it") } }
E
u text-plus-number "'+' joins the text \"8\" with 1*'+' joins the text \"8\" with 1*81 81 xnull x/0" <<'E'
val n = run { echo 8 }
try { println(n + 1) } catch (e) { println(e.message) }
try { println("8" + 1) } catch (e) { println(e.message) }
println("8" + 1.toString(), "$n${1}")
val x = null
println("x" + x.toString(), "x" + (x ?: ""))
E
u task-input "s:2: task build: the inputs nosuch9/*.cc match no file/1" build <<'E'
run { touch out9.txt }
task("build", inputs = ["nosuch9/*.cc"], outputs = ["out9.txt"]) { }
E
u job-pool "b c: sleep: timed out after 0.9 s a/0" <<'E'
val a = run { sleep 2 }.start()
val b = run { sleep 0.1 }.start()
val c = run { sleep 9 }.timeout(0.9).start()
val pool = [a, b, c]
while (pool.isNotEmpty()) { val j = waitAny(pool); pool.remove(j);
  try { j.wait(); println(if (j === a) "a" else "b") } catch (e) { println("c: ${e.message}") } }
E
# a regex replace with a lambda splices by match positions, which count characters
u replace-chars "a<éé>b<é> 4/0" <<'E'
println(re { é+ }.replace("aéébé") { "<" + it.value + ">" }, re { x }.find("héé x").start)
E
# Unicode case
u case-unicode "ÜBER SS οδος/0" <<'E'
println("über ß".uppercase(), "ΟΔΟΣ".lowercase())
E
# whitespace and key spelling
u trim-map "1 true s:3: the map has the key \"1\" (text), not 1 (a number); look it up as k.toString()/1" <<'E'
println(" x".trim().length, "　".isBlank())
val m = ["1": 2]
println(m[1])
E
# a range and a loop refuse what would be skipped quietly
u range-loop "true s:3: the list changed size inside a loop over it, so an element would be skipped or seen twice"\
" (Kotlin throws); loop over a copy: for (x in l.toList())/1" <<'E'
println(3 in 1..5)
val l = [1, 2]
for (x in l) l.remove(x)
E
# a signal runs finally
k signal 1500 <<'E'
try { println("ready"); sleep(10) } finally { println("cleanup") }
E
[ "$(cat o | tr '\n' ' ')" = "ready cleanup " ] && echo "ok signal-runs-finally" || { echo "BAD signal-runs-finally: $(cat o)"; bad=1; }
DF=
# a finally runs on a signal within the 5 s cleanup budget, its own loop too
k task-finally 5600 <<'E'
task("default") { try { while (true) { } } finally { while (true) { } } }
E
k lambda-loop 1000 <<'E'
println(re { a }.replace("aaa") { while (true) { }; "b" })
E
k watch-wait 1500 <<'E'
watch(["*.none"]) { false }
E
k task-sql 1500 <<'E'
task("default") { sql { with recursive c(x) as (select 1 union all select x + 1 from c) select count(*) from c } }
E
[ "$(cat ok1)" = plain ] && echo ok untouched || { echo BAD untouched; bad=1; }

# spec/16 WP0a: the options box, Bytes, a Sequence, the stubs
u wp0a-options '<1|2> a b  the b/0' <<'E'
task("a") { println("a") }
task("b", deps = ["a"], desc = "the b") { println("b") }
println([1, 2].joinToString(separator = "|", prefix = "<", postfix = ">"))
E
u wp0a-options-run '<1|2>/0' <<'E'
println([1, 2].joinToString(separator = "|", prefix = "<", postfix = ">"))
E
u wp0a-task-unknown "s:1:11: task has no option 'after'; its options are deps, inputs, outputs, desc [[]D8]/2" <<'E'
task("a", after = ["b"]) { }
E
u wp0a-bytes 'héllo 6 Bytes(size=6)/0' <<'E'
val b = "héllo".toBytes()
println(run { cat }.input(b).text(), b.size, b)
E
u wp0a-bytes-word 's:2: Bytes is not a command argument*/1' <<'E'
val b = "x".toBytes()
run { echo $b }
E
u wp0a-sequence '[[]2, 4] s:3: a Sequence is not a command argument*/1' <<'E'
val s = (1..2).asSequence().map { it * 2 }
println(s.toList())
run { echo ${[1].asSequence()} }
E
u wp0a-task-value 'ran/0' default <<'E'
task("default") { println("ran"); [1].asSequence() }
E
u wp0a-stubs 'function []/0' <<'E'
println(awaitAll)
println(awaitAll([]))
E

# a signal ends a transaction block, which rolls the transaction back (no hot journal is left)
DF=--untrusted
rm -f tx.db*
k sql-tx-signal 1500 <<'E'
val db = sqlite.open("tx.db")
sql(db) { create table t(a) }
db.transaction { sql(db) { insert into t values (1) }; while (true) { } }
E
[ -f tx.db ] && [ ! -f tx.db-journal ] && echo ok sql-tx-journal || { echo BAD sql-tx-journal; bad=1; }
u sql-tx-rolledback '0/0' <<'E'
println(sqlite.open("tx.db").use { sql(it) { select count(*) from t }.scalar() })
E

# x in ($xs): the IN lists of a block hold up to 1,000,000 values together (spec/16 §6.7)
u sql-in-limit '1/0' <<'E'
println(sql { select count(*) from (select 1) where 1 in (${(1..100001).toList()}) and 2 in (${(1..400000).toList()}) }.scalar())
E
# the fast paths of 'in', '%', templates, '<' and string '+'
u fast-in-list "true|true|false|false|true|true|false|true|true|false|false|true|true E:'in' compares the text"\
" \"2\" with the number 2|E:'in' compares the text \"3\" with the number 3|false|true|E:contains() compares the"\
" text \"2\" with the number 2 false|true|true|true|false|false/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(",") } }
val nan = 0.0.toDouble() / 0.0.toDouble()
val xs = [1, "a", 2.0, null, true, [1], 1 / 2, nan, 4611686018427387903, "2x"]
println([1, 2, 3, 0, 4611686018427387903, "a", "b", null, true, false, nan, 0.5, [1]].map { v -> t { v in xs } }.joinToString("|"))
println([t { "2" in [1, 2] }, t { 3 in ["1", "3"] }, t { 3 in ["1", "x"] }, t { 3 in ["3", 3] }, t { [1, "2"].contains(2) }].joinToString("|"))
println([t { 9007199254740993 in [9007199254740992.0] }, t { 9007199254740992 in [9007199254740992.0] }, t { 7 in [7.0] }, t { 0 in [-0.0] }, t { "x" in [nan, null] }, t { 1 in [] }].joinToString("|"))
E
u fast-ops "1|-1|E:division by zero|E:'%' takes integers (it is Kotlin's rem)|1 a7b-3|x0.5y2.5|E:1/3 is a"\
" fraction with no decimal form|E:\${nul} is null false|true|true|E:'<' compares two numbers or two strings"\
" 1010|E:'+' joins the text \"10\" with 7|ab7|70.5/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(";").substringBefore(",") } }
val a = 7
val b = -3
val z = 0
val h = 1 / 2
val nul = null
println([t { a % b }, t { -a % 3 }, t { a % z }, t { h % 1 }, t { a % 2.0 }].joinToString("|"))
println([t { "a${a}b${b}" }, t { "x${h}y${2.5}" }, t { "x${1 / 3}" }, t { "x${nul}" }].joinToString("|"))
println([t { a < b }, t { b <= b }, t { h < a }, t { a < "b" }].joinToString("|"))
val s = "10"
println([t { s + s }, t { s + a }, t { "ab" + a }, t { a.toString() + h.toString() }].joinToString("|"))
E
uu fast-in-trace "2 s:1: 'in' compares the text \"3\" with the number 3, which differ in dialectsh script (text"\
" is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"3\"   at look"\
" s:1)   at walk s:2)   at s:4/1" <<'E'
fun look(xs, i) { return i in xs }
fun walk(xs) { var c = 0; for (i in 0 until 5) { if (look(xs, i)) c = c + 1 }; return c }
println(walk([1, 2]))
println(walk(["9", "3"]))
E

cd /; rm -rf "$T"; exit $bad
