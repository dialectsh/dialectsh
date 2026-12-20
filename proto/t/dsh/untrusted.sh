#!/bin/sh
# SPDX-License-Identifier: MIT
# untrusted dsh (level 2, spec/10-dsh.md "Untrusted dsh"): under a policy a script runs in this state, with the runtime's allow-list. t/dsh/untrusted.sh [dsh]
D=${1:-$(dirname "$0")/../../build/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; LIB=$(realpath "$(dirname "$0")/../../lib"); T=$(mktemp -d); cd "$T" || exit 1; bad=0
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
if got=$(timeout 10 "$D" --untrusted --dialect bash -c 'echo hi' 2>&1) && [ "$got" = hi ]; then
  echo "ok bash-startup"
else
  echo "BAD bash-startup: $got"
  bad=1
fi
# This probe also works through untrusted3.sh's wrapper, which refuses the Lua dialect.
if ! buildprobe=$(DSH_OWNED=1 timeout 10 env -u DSH_POLICY -u DSH_UNTRUSTED "$D" --dialect dsh -c 'println("build-probe")' 2>&1); then
  echo "BAD build probe: $buildprobe"; exit 1
fi
case $buildprobe in
  *"dialectsh: owned objects open at the end: 0") devbuild=1;;
  build-probe) devbuild=0;;
  *) echo "BAD build probe: $buildprobe"; exit 1;;
esac
# u NAME WANT [ARGS]: the script on stdin runs under the policy; WANT is a case pattern of the output (both streams, file name cut, lines joined)/status
# call traces are left out (DSH_NOTRACE); uu NAME WANT keeps them
NT=1
uu() { NT=; u "$@"; NT=1; }
# a release build has no lua dialect to refuse as trusted code: the name is unknown there (the session's own env is scrubbed, so DSH_TEST_LUA does not reach it)
LW='*trusted code*'; [ "$(env -u DSH_LIB "${STRANDS_BIN:-$D}" --dialect lua -c 'io.write(tostring(vp.libembedded()))' 2>/dev/null)" = true ] && LW="*unknown dialect 'lua'*"
u() { n=$1 want=$2; shift 2; cat > s.dsh; got=$(DSH_NOTRACE=$NT timeout 15 "$D" $DF s.dsh "$@" 2>&1 </dev/null); st=$?; got=$(printf %s "$got" | sed '/^  [ 0-9]* | /d'); got=$(printf %s "$got" | sed 's,[^ ]*s\.dsh:,s:,g' | tr '\n\t' '  ')/$st; case $got in $want) echo "ok $n";; *) echo "BAD $n: want '$want' got '$got'"; bad=1;; esac; }
# k NAME MS: the script on stdin is ended by one TERM within MS milliseconds
k() { n=$1 want=$2; cat > s.dsh; "$D" s.dsh </dev/null >o 2>&1 & p=$!; sleep 0.6; t0=$(date +%s%N); kill -TERM $p; ( sleep 6; kill -KILL $p 2>/dev/null ) & w=$!; wait $p 2>/dev/null; st=$?; ms=$(( ($(date +%s%N)-t0)/1000000 )); kill $w 2>/dev/null; if [ $st = 143 ] && [ $ms -lt $want ]; then echo "ok $n"; else echo "BAD $n: status $st after $ms ms: $(head -c 200 o)"; bad=1; fi; }
cat > p.lua <<'E'
local log = os.getenv("DSH_AUDIT")
R.hooks[1] = function(S, ev)
  if log then local f = io.open(log, "a") f:write(ev.kind, " ", ev.name or ev.mode or "", " ", ev.argv and table.concat(ev.argv, " ") or ev.real or ev.path, "\n") f:close() end
  if ev.kind == "exec" and (ev.name == "rm" or ev.name == "uname" or (ev.real and ev.real:find("/rm$"))) then return {deny = true} end
  if ev.kind == "open" and (ev.real or ev.path):find("/sec[^/]*$") then return {deny = true} end
  if ev.kind == "open" and (ev.real or ev.path):find("/secdir/") then return {deny = true} end
  if ev.kind == "open" and ev.mode ~= "<" and (ev.real or ev.path):find("/ro[^/]*$") then return {deny = true} end
end
E
echo secret > sec; echo plain > ok1; echo old > ro1; DSH_POLICY=$T/p.lua; export DSH_POLICY

# it runs, and what it may do works
u runs 'hi plain 2/0' <<'E'
println(run { echo hi }, run { cat ok1 }, run { cat ok1 | wc -l }.toInt() + 1)
E
u values '\[1, 2\] \[a: 1\] 3 x-x ok/0' <<'E'
val m = [a: 1]
println([1, 2], m, "abc".length, ["x", "x"].joinToString("-"), if (m.a == 1) "ok" else "no")
E
u blocks 'a1 \[1, 2\] true 2/0' <<'E'
sql { create table t(x); insert into t values (1), (2) }
println(awk { BEGIN { print "a" 1 } }, sql { select x from t }.map { it.x }, re { a+ }.matches("aa"), sh { echo 2 })
E
u files-and-env 'b.db x.db yes/3' <<'E'
sql(sqlite.open("x.db")) { create table t(x) }
sql(sqlite.open("b.db")) { create table t(x) }
env.DSH_T = "yes"
println(glob("*.db").joinToString(" "), sh { echo $DSH_T })
exit(3)
E

# a captured job's files are outside the policy: refused under one
u job-capture-policy "s:1: .capture() is not available to an untrusted script yet*/1" <<'E'
val a = run { echo one }.capture().start()
E
# commands go through the policy: run, sh, awk, sql
u run-denied '126 rm: denied by policy 126 s:3: rm: denied by policy/126' <<'E'
try { run { rm -f ok1 } } catch (e) { println(e.status, e.message) }
try { run { /bin/rm -f ok1 } } catch (e) { println(e.status) }
run { rm -f ok1 }
E
u run-redirect 's:1: echo: sec: denied by policy/1' <<'E'
run { echo x > sec }
E
u run-read '*Permission denied caught 1/0' <<'E'
try { run { cat sec } } catch (e) { println("caught", e.status) }
E
u run-env-policy 'caught 126/0' <<'E'
env.DSH_POLICY = "/nonexistent"
try { run { rm -f ok1 } } catch (e) { println("caught", e.status) }
E
u sh-denied '*rm: denied by policy *uname: denied by policy in-sh 126 126 1/0' <<'E'
println(sh { set +e; echo in-sh; rm -f ok1; echo $?; uname; echo $?; cat sec 2>/dev/null; echo $? })
E
u sh-eval '*denied by policy *denied by policy 126 126/0' <<'E'
println(sh { set +e; eval 'rm -f ok1'; echo $?; sh -c 'rm -f ok1'; echo $? })
E
u awk-system '*rm: denied by policy *uname: denied by policy *rm: denied by policy 126 \[\] closed/0' <<'E'
println(awk { BEGIN { r = system("rm -f ok1"); print r; "uname" | getline x; print "[" x "]"; close("uname"); printf "" | "rm -f ok1"; close("rm -f ok1"); print "closed" } })
E
u awk-files "awk: can't open file sec * caught awk: can't open file ro1 * caught plain/0" <<'E'
try { println(awk("sec") { { print } }) } catch (e) { println("caught") }
try { awk { BEGIN { print "x" > "ro1" } } } catch (e) { println("caught") }
println(awk("ok1") { { print } })
E
# awk refuses a buffer over 1 GiB as an error of the command; tac keeps NULs
u awk-too-long "awk: string or record too long in format2 * caught cZd aZb 1000/0" <<'E'
try { awk { BEGIN { printf("%2000000000d", 1) } } } catch (e) { println("caught") }
println(run { printf 'a\0b\nc\0d\n' | tac | tr '\0' Z })
println(run { head -c 1000 /dev/zero | tac | wc -c })
E
# awk's variables reach it when awk runs as a child of our binary (no DSH_ names: those are scrubbed)
for iso in DSH_ISOLATE=all DSH_NOUNSHARE=1 DSH_EMBED=0; do export "$iso"
u "awk-vars-child $iso" 'plain b 3 1/0' <<'E'
println(awk("ok1", [n: 2, s: "x\\y"]) { { print } }, awk([n: 2]) { BEGIN { "echo a b c" | getline; print $n } }, awk([n: 3]) { BEGIN { print n } }, awk([n: 10]) { BEGIN { print (n > 9) } })
E
unset "${iso%%=*}"; done
u sql-denied 'caught*denied by policy* caught*denied by policy*/0' <<'E'
try { sqlite.open("sec.db") } catch (e) { println("caught", e) }
try { sqlite.open("ro.db") } catch (e) { println("caught", e) }
E
# the policy answers before sqlite.open looks at what is there (missing, a link)
ln -s sec seclink; ln -s ok1 oklink
u sql-denied-first 'secnone.db: denied by policy seclink: denied by policy sec: denied by policy oklink: a symbolic link none.db: No such file or directory/0' <<'E'
for (f in ["secnone.db", "seclink", "sec", "oklink", "none.db"]) { try { sqlite.open(f, "rw") } catch (e) { println(e.message.substringAfter(": ").substringAfterLast("/")) } }
E
# inside a denied tree, a path that does not resolve (a missing directory, a file
# where a directory should be) is denied before its failure shows
mkdir -p secdir/realdir; echo x > secdir/regfile
u sql-denied-tree 'x.db: denied by policy x.db: denied by policy x.db: denied by policy x.db: denied by policy/0' <<'E'
for (f in ["secdir/realdir/sub/x.db", "secdir/regfile/sub/x.db", "secdir/nosub/deep/x.db", "secdir/x.db"]) { try { sqlite.open(f, "rw") } catch (e) { println(e.message.substringAfter(": ").substringAfterLast("/")) } }
E
u nested-dsh '*rm: denied by policy 126 m.dsh:1: rm: denied by policy 126/0' "$D" <<'E'
println(run { ${args[0]} -c "rm -f ok1; echo \$?" })
println(sh(args[0]) { set +e; echo 'run { rm -f ok1 }' > m.dsh; "$1" m.dsh; echo $? })
E
export DSH_AUDIT=$T/a.log
u audit 'done/0' <<'E'
sh { true }
awk { BEGIN { } }
sql(sqlite.open("au.db")) { create table t(x) }
println("done")
E
unset DSH_AUDIT; for x in 'exec sh sh -e -o pipefail -c' 'exec awk awk --' 'open <> .*/au.db$' 'open <> .*/au.db-journal$'; do grep -q "^$x" a.log && echo "ok audit $x" || { echo "BAD audit $x: $(cat a.log)"; bad=1; }; done
[ "$(cat ok1 sec ro1)" = "plain
secret
old" ] && echo ok untouched || { echo BAD untouched; bad=1; }

# no trusted Lua from inside: sh, run, nested scripts
u sh-lua-dialect "$LW" "$D" <<'E'
sh(args[0]) { "$1" --dialect lua -c 'print(vp)' }
E
u sh-lua-env "$LW" "$D" <<'E'
sh(args[0]) { env -i "$1" --dialect lua -c 'print(vp)' }
E
u run-lua-dialect "$LW" "$D" <<'E'
run { ${args[0]} --dialect lua -c "print(vp)" }
E

# the allow-list: no raw handles, internals or runtime tables reach the script
u no-db-handle 's:1: a database has no property *h*/1' <<'E'
println(sqlite.open("x.db").h)
E
u no-db-method 's:1: a database has no method *exec*/1' <<'E'
sqlite.memory().exec("select 1")
E
u no-sqlite-fields 'caught caught caught/0' <<'E'
try { println(sqlite.open) } catch (e) { println("caught") }
try { sqlite.open = 1 } catch (e) { println("caught") }
try { println(sqlite["open"]) } catch (e) { println("caught") }
E
u no-regex-handle 'a+ caught caught/0' <<'E'
val r = re { a+ }
println(r.pattern)
try { println(r.h) } catch (e) { println("caught") }
try { println(r.whole) } catch (e) { println("caught") }
E
u result-is-data '\[stdout: hi , stderr: , status: 0, signal: null, stages: \[\[name: echo, status: 0, signal: null\]\]\] echo/0' <<'E'
val r = run { echo hi }.result()
println(r, r.stages[0].name)
E
u no-job-internals 'caught caught done/0' <<'E'
val j = run { true }.start()
try { println(j.P) } catch (e) { println("caught") }
try { j.c.jobs } catch (e) { println("caught") }
j.wait()
println("done")
E
u no-pool "s:1:13: '.start()' takes no arguments, not 1 */2" <<'E'
run { true }.start([startjob: { p, c -> println(c) }])
E
u one-stream '1 Sequence/0' <<'E'
val l = [run { echo a }.stream()]
println(l.size, l[0])
E
u failure-is-data '1 false: exit status 1 \[\[name: false, status: 1, signal: null\]\] caught caught/0' <<'E'
try { run { false } } catch (e) {
  println(e.status, e.message, e.stages)
  try { println(e.k) } catch (e2) { println("caught") }
  try { e.status = 3 } catch (e2) { println("caught") }
}
E
u error-is-data 'error:true error:true/0' <<'E'
fun kind(e) = e.kind + ":" + (e.message.length >= 0 && e.line > 0 && e == e.copy())
try { [1].get(5) } catch (e) { println(kind(e)) }
try { sql { nonsense } } catch (e) { println(kind(e)) }
E
u env-object 'env yes caught yes/0' <<'E'
env.X_Y = "yes"
println(env, env.X_Y)
try { env.keys() } catch (e) { println("caught") }
for (x in env) { if (x.key == "X_Y") println(x.value) }
E
u format-text 'database :memory: \[1\] sqlite/0' <<'E'
println("%s %s %s".format(sqlite.memory(), [1], sqlite))
E
u reserved 's:1:5: names starting with *__* are reserved \[D3\]/2' <<'E'
val __d = 1
E
u reserved-use 's:1:9: unknown name *__d* \[D5\]/2' <<'E'
println(__d)
E
u reserved-sh 's:1:12: unknown name *__sh* \[D5\]/2' <<'E'
println("${__sh}")
E
u env-name '1 2/0' <<'E'
val _ENV = 1
fun f(_ENV) = _ENV + 1
println(_ENV, f(1))
E

# limits: long native calls are capped; a loop ends with the signal
u repeat 'caught caught caught caught caught caught/0' <<'E'
try { "xx".repeat(50000000) } catch (e) { println("caught") }
try { "xx".repeat(4611686018427387903) } catch (e) { println("caught") }
try { "x".padEnd(4611686018427387903, "abc") } catch (e) { println("caught") }
try { "x".padStart(100000000) } catch (e) { println("caught") }
try { "x".padEnd(100000000, "ab") } catch (e) { println("caught") }
try { "a".repeat(10000).replace("a", "b".repeat(10000)) } catch (e) { println("caught") }
E
u re-replace 'caught/0' <<'E'
try { re { a }.replace("a".repeat(10000), "b".repeat(10000)) } catch (e) { println("caught") }
E
u sql-blob 'caught*too big*/0' <<'E'
try { sql { select zeroblob(100000000) as z } } catch (e) { println("caught", e) }
E
# the text builders are capped as repeat is (64 MiB, spec/16 §1), the size kept as the text grows, so one value
# shown many times (a list of one long string, YAML aliases) is refused before its text is built.

u builders-cap 'joinToString-capped joinToString-capped toString-capped toString-capped toString-capped toString-capped toJson-capped toJson-capped toJson-capped toJson-capped toToml-capped toIni-capped text-capped/0' <<'E'
val big = "x".repeat(67108860)
val l = [big, big]
val m = [a: big, b: big]
fun t(f: () -> Any) { try { f(); println("made") } catch (e) { println(e.message.replace(re { ^.*?:\d+: }, "").replace(re { : the result would be longer than \d+ bytes$ }, "-capped")) } }
t { l.joinToString("") }
t { l.asSequence().joinToString("") }
t { "$l" }
t { l.toString() }
t { [[l]].toString() }
t { m.toString() }
t { l.toJson() }
t { l.toJson(indent = 2) }
t { m.toJson() }
t { [big, ""].toJson() }
t { [a: l].toToml() }
t { [s: m].toIni() }
t { XmlNode("a", null, l).text }
E
# the probe's alias bomb: 900 nodes of YAML, 90 MB of text
u builders-cap-yaml 'toJson-capped toJson-capped toString-capped 3000000 30/0' <<'E'
fun t(f: () -> Any) { try { f(); println("made") } catch (e) { println(e.message.replace(re { ^.*?:\d+: }, "").replace(re { : the result would be longer than \d+ bytes$ }, "-capped")) } }
val s0 = "y".repeat(100000)
val d = ("s0: &s0 $s0\ns1: &s1 [" + (1..30).map { "*s0" }.joinToString(",") + "]\ns2: [" + (1..30).map { "*s1" }.joinToString(",") + "]\n").parseYaml()
t { d.toJson() }
t { d.toJson(indent = 1) }
t { "$d" }
println(d["s1"].joinToString("").length, d["s2"].size)
E
# the writers whose text is slow to make at 64 MiB (toYaml, toXml) run with the cap lowered to 1 MiB: a copy of the
# library with MAXSTR changed, which a development build reads (DSH_LIB); a release build reads its own, and skips this
L0=$DSH_LIB L=${DSH_LIB:-$LIB}
if [ -f "$L/rt/dshcore.lua" ]; then mkdir lowlib; cp -r "$L"/. lowlib/; sed -i 's/^local MAXSTR = 1 << 26 /local MAXSTR = 1 << 20 /' lowlib/rt/dshcore.lua; fi
echo 'try { "x".repeat(1048577); println("long") } catch (e) { println("low") }' > low.dsh
if [ "$(DSH_LIB=$T/lowlib DSH_NOCACHE=1 timeout 15 "$D" $DF low.dsh 2>/dev/null)" = low ]; then export DSH_LIB=$T/lowlib DSH_NOCACHE=1
u builders-cap-low 'toYaml-capped toYaml-capped made toYamlAll-capped toXml-capped toXml-capped toJson-capped toString-capped joinToString-capped made made/0' <<'E'
fun t(f: () -> Any) { try { f(); println("made") } catch (e) { println(e.message.replace(re { ^.*?:\d+: }, "").replace(re { : the result would be longer than \d+ bytes$ }, "-capped")) } }
val big = "x".repeat(600000)
val l = [big, big]
t { l.toYaml() }
t { [l].toYamlAll() }
t { [[big]].toYamlAll() }
t { [[big], [big]].toYamlAll() }
t { XmlNode("a", null, l).toXml() }
t { XmlNode("a", null, [XmlNode("b", null, l)]).toXml(indent = 2) }
t { (1..2000).map { "x".repeat(1000) }.toJson() }
t { (1..2000).map { [it, "x".repeat(1000)] }.toString() }
t { (1..2000).map { "x".repeat(1000) }.asSequence().joinToString() }
t { (1..1000).map { "x".repeat(1000) }.joinToString() }
t { (1..1000).map { "x".repeat(1000) }.toJson(indent = 2) }
E
unset DSH_NOCACHE; if [ -n "$L0" ]; then DSH_LIB=$L0; else unset DSH_LIB; fi; else echo "skip builders-cap-low (the library is built in)"; fi
k loop 1000 <<'E'
while (true) { }
E
k catch-loop 1000 <<'E'
while (true) { try { while (true) { } } catch (e) { } }
E
k command 1500 <<'E'
while (true) { try { run { sleep 5 } } catch (e) { } }
E
k sql 1500 <<'E'
sql { with recursive c(x) as (select 1 union all select x + 1 from c) select count(*) from c }
E
# a finally runs on TERM and its loop is ended by the 5 s cleanup budget
k finally-loop 5600 <<'E'
try { while (true) { } } finally { while (true) { } }
E

# without a policy, --untrusted is the same level
unset DSH_POLICY; DF=--untrusted
u flag 's:1: a database has no property *h*/1' <<'E'
println(sqlite.memory().h)
E
# blocks and features added after level 2: awk, jq, make, task, data classes (under the policy again)
DSH_POLICY=$T/p.lua; export DSH_POLICY; DF=; echo plain > ok1
u awk-policed '*rm: denied by policy*after*s:2: uname: denied by policy/126' <<'E'
println(awk { BEGIN { system("rm ok1"); print "after" } })
run { uname }
E
u awk-kept 'plain/0' <<'E'
println(run { cat ok1 })
E
u jq-data '\[\[10, 20\]\] P(x=2)/0' <<'E'
data class P(val x)
println(jq([1, 2]) { map(. * 10) }, P(1).copy(x = 2))
E
u make-task 'from make/0' m <<'E'
make {
  x:
  	@echo from make
}
task("m", deps = ["x"]) { }
E
u make-denied '*rm: denied by policy*x] Error 126*/1' m <<'E'
make {
  x:
  	@rm ok1
}
task("m", deps = ["x"]) { }
E
u regex-inside '*has no property*/1' <<'E'
println(re { a+ }.h)
E
# hoisting: the jumps and stubs of the compiler stay inside the script's locals and __d
u hoisted '1 2 P(x=3)*called before line 4 has run*/1' <<'E'
println(f(), g(), P(3))
println(h())
fun f() = 1
val y = 2
fun g() = 2
fun h() = y
data class P(val x)
E

# sh { } has errexit and pipefail as sh's own options, not a set command a policy could refuse
cat > pset.lua <<'E'
R.hooks[1] = function(S, ev) if ev.kind == "exec" and ev.name == "set" then return {deny = true} end end
E
DSH_POLICY=$T/pset.lua u sh-errexit-policy 's:1: sh: exit status 1/1' <<'E'
sh { false; echo continued }
E

# the look policy holds for task inputs and outputs and for watch; touch creates only what
# the policy allowed, exclusively: a FIFO that appears meanwhile is given a new time, never opened
cat > plook.lua <<'E'
R.events = {"exec", "open", "look", "fs"}
R.hooks[1] = function(S, ev)
  local p = ev.real or ev.path or ""
  if ev.kind == "look" and p:find("/hid[^/]*$") then return {deny = true} end
  if ev.kind == "open" and ev.excl and p:find("/racefifo$") then os.execute("mkfifo '" .. p .. "'") end
end
E
echo hidden > hid1; rm -f racefifo
DSH_POLICY=$T/plook.lua u look-task-input '*hid1: denied*/1' <<'E'
task("default", inputs = ["hid1"], outputs = ["out1"]) { println("ran") }
E
DSH_POLICY=$T/plook.lua u look-task-output '*hid1: denied*/1' <<'E'
task("default", inputs = ["ok1"], outputs = ["hid1"]) { println("ran") }
E
DSH_POLICY=$T/plook.lua u look-task-allowed 'ran/0' <<'E'
task("default", inputs = ["ok1"], outputs = ["out2"]) { println("ran") }
E
DSH_POLICY=$T/plook.lua u look-watch '*hid1: denied*/1' <<'E'
watch(["ok1", "hid1"]) { false }
E
DSH_POLICY=$T/plook.lua u touch-raced 'true true/0' <<'E'
File("racefifo").touch()
println(File("racefifo").exists(), run { test -p racefifo }.ok())
E
rm -f racefifo

# call traces (spec/10 "Call traces"): the error line as before, then the script's functions, innermost first
uu trace-calls "s:2: null has no 'bar'; use ?.bar   at inner s:2)   at middle s:4)   at outer s:6)   at s:7/1" <<'E'
fun inner(m) {
  return m.bar
}
fun middle(x) = inner(x)
fun outer() {
  middle(null) }
outer()
E
# a lambda, a when as a value (a function of the compiler's own: its line is kept) and a try with finally that lets the error through
uu trace-lambda-finally "cleanup s:3: null has no 'foo'; use ?.foo   at pick s:3)   at lambda s:6)   at helper s:6)   at guarded s:8)   at s:9/1" <<'E'
fun pick(x) = when (x) {
  1 -> "one"
  else -> x.foo
}
fun helper(xs) {
  xs.forEach { println(pick(it)) } }
fun guarded(xs) {
  try { helper(xs) } finally { println("cleanup") } }
guarded([null])
E
# a command that fails in a shared helper: which call it was
uu trace-command "s:2: false: exit status 1   at deploy s:2)   at s:4/1" <<'E'
fun deploy(ok) {
  if (ok) run { true } else run { false } }
deploy(true)
deploy(false)
E
# recursion: the same line is counted; an error at the top level, or in a catch body, has no trace
uu trace-recursion "1 s:2: bottom   at f s:2)   (3 more of the line above)   at s:4/1" <<'E'
fun f(n) {
  if (n == 0) throw "bottom"; f(n - 1) }
println("x".length)
f(3)
E
uu trace-top-only "s:2: null has no 'x'; use ?.x/1" <<'E'
val m = null
println(m.x)
E
# an error out of db.use { } and db.transaction { }: the blocks keep the trace (they roll back and close first)
uu trace-db "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:4)   at work s:3)   at lambda s:8)   at s:8/1" <<'E'
fun bad(x) { return x.foo }
fun work(db) {
  db.transaction {
    bad(null)
  }
}
val db = sqlite.open(":memory:")
db.use { work(it) }
E
# a deep stack: its inner and outer end, the calls between left out (level 3: core/mod_usand.c trace())
uu trace-deep "start s:2: too many nested calls (stack overflow); does a function call itself without end?   at f s:2)   (* more of the line above)   ...   at f s:2)   (* more of the line above)   at s:3/1" <<'E'
println("start")
fun f(n) = f(n + 1) + 1
println(f(0))
E
uu trace-catch-body "a s:3: boom/1" <<'E'
try { throw "a" } catch (v) {
  println(v)
  throw "boom" }
E
# the runtime blocks that run the script's code, clean up and raise its error again keep its trace (a task's body, which
# runs at the script's end, has no top-level line); and across await: the task's frames, then where it was awaited
uu trace-task "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at work s:2)   at lambda s:4)/1" build <<'E'
fun bad(x) { return x.foo }
fun work() { bad(null) }
task("lib") {
  work()
}
task("build", deps = ["lib"]) { println("not here") }
E
uu trace-writer "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:3)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
File("w.txt").useWriter { w ->
  bad(null)
}
E
DSH_POLICY=$T/plook.lua uu trace-tempdir "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
File.withTempDir { d -> bad(null) }
E
uu trace-sequence "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
println([1, 2].asSequence().map { bad(null) }.toList())
E
uu trace-await "1 s:1: deep   at inner s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at mid s:4)   at lambda s:7)   in the task started at s:6, awaited at:   at s:10/1" <<'E'
fun inner() { throw "deep" }
fun mid() {
  val c = async { inner() }
  c.await()
}
val b = async {
  mid()
}
println(async { 1 }.await())
b.await()
E
uu trace-unawaited "end s:1: lost   at bad s:1)   at lambda s:3)   in the task started at s:2, never awaited/1" <<'E'
fun bad() { throw "lost" }
async {
  bad()
}
println("end")
E
uu trace-async-blocks "4 s:1: null has no 'foo'; use ?.foo (in the task started on line 3)   at bad s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at s:3/1" <<'E'
fun bad(x) { return x.foo }
println(withTimeout(5) { scope { 1 } } + [1].mapAsync { it }.size + awaitAll(async { 2 })[0])
scope { async { bad(null) } }
E
uu trace-timeout "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   in the task started at s:2, awaited at:   at s:2/1" <<'E'
fun bad(x) { return x.foo }
withTimeout(5) { bad(null) }
E
# a caught failure of a task leaves no trace behind for a later error
uu trace-caught-task "caught s:5: null has no 'y'; use ?.y/1" <<'E'
fun bad() { throw "x" }
val t = async { bad() }
try { t.await() } catch (e) { println("caught") }
val m = null
println(m.y)
E
# a try that lets the error through in a task, or a runtime block there, keeps the
# task's frames and the awaiting ones (for a thrown value too); a test's or task's body keeps its trace at every level;
# a caught withTimeout leaves no task behind; a finally's own error is traced where it is raised; a long first parameter
# name; two functions on one line, and a try body on the line of a function
uu trace-task-finally "s:1: boom   at bad s:1)   at inTask s:2)   at lambda s:3)   in the task started at s:3, awaited at:   at caller s:3)   at s:4/1" <<'E'
fun bad() { throw "boom" }
fun inTask() { try { bad() } finally { } }
fun caller() { async { inTask() }.await() }
caller()
E
uu trace-task-finally-chain "s:1: null has no 'foo'; use ?.foo (in the task started on line 3)   at bad s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at mid s:4)   at lambda s:7)   in the task started at s:6, awaited at:   at top s:9)   at s:10/1" <<'E'
fun bad(x) { return x.foo }
fun mid() {
  val c = async { bad(null) }
  try { c.await() } finally { }
}
val b = async {
  mid()
}
fun top() { try { b.await() } finally { } }
top()
E
uu trace-test-body "s:1: fail   at bad s:1)   at lambda s:2)/1" test:foo <<'E'
fun bad() { throw "fail" }
test("foo") { bad() }
E
uu trace-task-throw "s:1: fail   at bad s:1)   at lambda s:2)/1" <<'E'
fun bad() { throw "fail" }
task("default") { bad() }
E
uu trace-timeout-caught "caught s:1: null has no 'foo'; use ?.foo   at bad s:1)   at later s:2)   at s:4/1" <<'E'
fun bad(x) { return x.foo }
fun later() { bad(null) }
try { withTimeout(5) { bad(null) } } catch (e) { println("caught") }
later()
E
uu trace-finally-own "s:1: null has no 'foo'; use ?.foo   at boom s:1)   at fromFin s:3)   at s:4/1" <<'E'
fun boom(x) { return x.foo }
fun fromTry() { boom(null) }
fun fromFin() { boom(null) }
try { fromTry() } finally { fromFin() }
E
uu trace-long-param "s:2: boom   at deepFunc s:2)   at caller s:4)   at s:6/1" <<'E'
fun deepFunc(this_is_a_very_long_parameter_name_exceeding_31_bytes) {
  throw "boom" }
fun caller() {
  deepFunc(1)
}
caller()
E
uu trace-one-line "s:1: boom   at f s:1)   at g s:1)   at s:1/1" <<'E'
fun f() { throw "boom" }; fun g() { f() }; g()
E
uu trace-try-on-fun-line "s:1: boom   at bad s:1)   at lambda s:2)   at f s:2)   at s:3/1" <<'E'
fun bad() { throw "boom" }
fun f() { [1].forEach { d -> try { bad() } finally { } } }
f()
E
# a lambda's key is its own as a named function's is: not a function's with the same
# parameter on its line, not another lambda's, not a try body's; a catch body's is never a function's
uu trace-lambda-fun-line "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   at s:1/1" <<'E'
fun a(x) { return x }; val g = { x -> x.foo }; g(null)
E
uu trace-fun-lambda-line "s:1: null has no 'foo'; use ?.foo   at a s:1)   at s:1/1" <<'E'
val g = { x -> x }; fun a(x) { return x.foo }; a(null)
E
uu trace-two-lambdas "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   (1 more of the line above)   at s:1/1" <<'E'
val f = { x -> x.foo }; val g = { x -> f(x) }; g(null)
E
uu trace-two-it-lambdas "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   (1 more of the line above)   at s:1/1" <<'E'
val f = { it.foo }; val g = { f(it) }; g(null)
E
uu trace-lambda-try-line "s:1: null has no 'foo'; use ?.foo/1" <<'E'
val f = { -> 1 }; try { val x = null; println(x.foo) } finally { }
E
uu trace-catch-fun-line "s:1: null has no 'foo'; use ?.foo/1" <<'E'
fun f(e) { return e }; try { throw "x" } catch (e) { val m = null; println(m.foo) }
E
# in a task, a finally's own error with the text of the try's is traced where the finally
# raised it; one that ends well leaves the try's trace
uu trace-task-finally-own "s:1: null where a value is needed (!!) (in the task started on line 4)   at bad s:1)   at fromFin s:3)   at lambda s:4)   in the task started at s:4, awaited at:   at s:5/1" <<'E'
fun bad() { val x: String? = null; return x!!.length }
fun fromTry() { bad() }
fun fromFin() { bad() }
val t = async { try { fromTry() } finally { fromFin() } }
t.await()
E
uu trace-task-finally-well "s:1: null where a value is needed (!!) (in the task started on line 4)   at bad s:1)   at fromTry s:2)   at lambda s:4)   in the task started at s:4, awaited at:   at s:5/1" <<'E'
fun bad() { val x: String? = null; return x!!.length }
fun fromTry() { bad() }
fun fromFin() { try { bad() } catch (e) { } }
val t = async { try { fromTry() } finally { fromFin() } }
t.await()
E
# a task's failure that ends the task that started it (never awaited there) says so, then
# the trace goes on with that task
uu trace-kid-unawaited "s:1: null has no 'foo'; use ?.foo (in the task started on line 2)   at bad s:1)   at lambda s:4)   in the task started at s:3, never awaited   in the task started at s:2, awaited at:   at s:8/1" <<'E'
fun bad(x) { return x.foo }
val t = async {
  async {
    bad(null)
  }
  1
}
t.await()
E

# no memory for a strand's state or the copies it starts with: a launch that failed, caught, never the end of the
# process. A 60 MB environment is copied for each job under a 1.2 GB limit;
# also without a policy (trusted). A launch may also pass and the stage fail later for want of memory (building its
# command's environment in its own state, or with no account at all): that is the job's launch failure, at wait()
# The copy may instead fail in the runtime's own state or the script's (seen on CI runners, with and without a
# policy): caught as "not enough memory" (on the runtime's side of the script, or bare), the script goes on.
cat > mem.dsh <<'E'
env["BIG"] = "x".repeat(60000000)
val js = []
try { for (i in 1..40) { js.add(run { sleep 5 }.start()) }; println("started") } catch (e) { println("caught", e.message) }
var late = 0
for (j in js) { if (j.isDone()) { try { j.wait() } catch (e) { if (e.why == "launch" && e.status == 126 && e.message.contains("cannot create strand: ")) late += 1 else println("other", e.message) } } else j.kill() }
if (late > 0) println("late")
println("alive")
E
# Where a seccomp filter refuses unshare(CLONE_FILES | CLONE_FS) (some container runners), strands run as processes:
# the cases that test thread strands skip there, with the reason, rather than fail.
printf '%s\n' 'local S=R.newstate() R.cur=S S.dialect="sh" R.eval(S,"(true)") print(vp.nounshare() and "processes" or "threads")' > strands.lua
strands=$(env -u DSH_POLICY -u DSH_UNTRUSTED "${STRANDS_BIN:-$D}" --dialect lua strands.lua 2>&1)
for m in policy trusted; do
  if [ "$strands" = processes ]; then echo "skip strand-nomem-$m (unshare refused: strands are processes, outside this memory limit)"; continue; fi
  got=$(if [ $m = trusted ]; then unset DSH_POLICY; fi; ulimit -c 0; ulimit -v 1200000; DSH_NOTRACE=1 timeout -k 2 60 "$D" $DF mem.dsh 2>&1 </dev/null; echo "/$?")
  case $(printf %s "$got" | tr '\n' ' ') in "caught "*"cannot create strand: "*" alive /0"|"caught not enough memory"*" alive /0"|"started late alive /0") echo "ok strand-nomem-$m" ;; *) echo "BAD strand-nomem-$m: $got"; bad=1 ;; esac; done
# a command whose own environment is larger than its stage kept for it fails after start(): at wait() when waited,
# and a job nobody waited for says so at the end
printf '%s\n' 'R.limits = {memory = 48 << 20} R.hooks[1] = function(S, ev) end' > p48.lua
cat > late.dsh <<'E'
val big = "x".repeat(20000000)
val j = run { X=$big cat }.input("hi\n").start()
try { j.wait(); println("waited") } catch (e) { println("caught", e.why, e.status) }
val k = run { X=$big cat }.input("hi\n").start()
println("not waited")
E
got=$(DSH_POLICY=$T/p48.lua DSH_NOTRACE=1 timeout -k 2 30 "$D" late.dsh 2>&1 </dev/null; echo "/$?")
# (at level 3 the second start() may already fail at its line: the launcher has no room for it then)
case $(printf %s "$got" | tr '\n' ' ') in "caught launch 126 "*"late.dsh:4: cat: cannot create strand: out of memory: "*"/126") echo "ok strand-late-unwaited" ;; *) echo "BAD strand-late-unwaited: $got"; bad=1 ;; esac
# a detached job nobody waits for says so too, and the status stays 0; the sh family prints the message and keeps
# status 0, as bash does
cat > latedet.dsh <<'E'
val big = "x".repeat(20000000)
run { X=$big cat }.input("hi\n").start().detach()
run { sleep 0.3 }.run()
println("after")
E
for l in 2 3; do
  got=$(DSH_POLICY=$T/p48.lua DSH_NOTRACE=1 timeout -k 2 30 "$D" --untrusted=$l latedet.dsh 2>&1 </dev/null; echo "/$?")
  # (the message comes when the job is next looked at: before or after the line that follows, both are right)
  case $(printf %s "$got" | tr '\n' ' ') in *"latedet.dsh:2: cat: cannot create strand: out of memory: "*"R.limits.memory in the policy) "*/0) case $got in *after*) echo "ok strand-late-detached-$l" ;; *) echo "BAD strand-late-detached-$l: $got"; bad=1 ;; esac ;; *) echo "BAD strand-late-detached-$l: $got"; bad=1 ;; esac; done
printf '%s\n' 'big=$(head -c 20000000 /dev/zero | tr "\0" x)' 'X=$big cat </dev/null &' 'sleep 0.3' 'echo after' > latesh.sh
got=$(DSH_POLICY=$T/p48.lua timeout -k 2 30 "$D" latesh.sh 2>&1 </dev/null; echo "/$?")
case $(printf %s "$got" | tr '\n' ' ') in "latesh.sh: 2: cat: cannot create strand: out of memory: "*" after /0") echo "ok strand-late-sh" ;; *) echo "BAD strand-late-sh: $got"; bad=1 ;; esac
# a path past a link whose target is missing (lk/l3 -> ../hide/a/b, no hide/a) is asked about where the link leads,
# never the name as written: the File API and redirections read it as denied, as a missing name inside the tree
mkdir -p lt/hide lt/lk; ln -s ../hide/a/b lt/lk/l3; ln -s ../hide/nope lt/lk/ln
printf '%s\n' 'R.events = {"exec", "open", "look"} R.hooks[1] = function(S, ev) if (ev.kind == "open" or ev.kind == "look") and tostring(ev.real):find("/lt/hide", 1, true) then return {deny = true} end end' > plink.lua
for n in l3 ln; do for c in 'File(f).readText()' 'File(f).writeText("x")' 'File(f).exists()' 'File(f).isFile()' 'run { cat < $f }' 'run { echo x > $f }'; do
  got=$(DSH_POLICY=$T/plink.lua DSH_NOTRACE=1 timeout -k 2 20 "$D" --dialect dsh -c "val f = \"lt/lk/$n/a/f\"; try { println($c) } catch (e) { println(e.message) }" 2>&1 </dev/null; echo "/$?")
  case $got in *"denied by policy"*/0) echo "ok link-dangling-denied $n $c" ;; *) echo "BAD link-dangling-denied $n $c: $got"; bad=1 ;; esac; done; done
# a loop of links (or more than 40) inside the denied tree, or reached from outside it, reads as denied: where it would
# lead stops being followed at the loop and is still asked about, never "Too many levels of symbolic links";
# a loop outside the tree keeps its own error (ELOOP: glibc's text on every C library)
ln -s loop lt/hide/loop; ln -s lb lt/hide/la; ln -s la lt/hide/lb; ln -s ../hide/loop lt/lk/toloop; : > lt/hide/h41
i=0; while [ $i -le 40 ]; do ln -s h$((i+1)) lt/hide/h$i; i=$((i+1)); done; ln -s ../hide/h0 lt/lk/toh0; ln -s self lt/lk/self
for n in hide/loop hide/la lk/toloop lk/toh0 hide/loop/x lk/toloop/x; do for c in 'File(f).readText()' 'File(f).writeText("x")' 'File(f).exists()' 'run { cat < $f }' 'run { echo x > $f }'; do
  got=$(DSH_POLICY=$T/plink.lua DSH_NOTRACE=1 timeout -k 2 20 "$D" --dialect dsh -c "val f = \"lt/$n\"; try { println($c) } catch (e) { println(e.message) }" 2>&1 </dev/null; echo "/$?")
  case $got in *"denied by policy"*/0) echo "ok link-loop-denied $n $c" ;; *) echo "BAD link-loop-denied $n $c: $got"; bad=1 ;; esac; done; done
for c in 'File(f).readText()' 'run { cat < $f }'; do
  got=$(DSH_POLICY=$T/plink.lua DSH_NOTRACE=1 timeout -k 2 20 "$D" --dialect dsh -c "val f = \"lt/lk/self\"; try { println($c) } catch (e) { println(e.message) }" 2>&1 </dev/null; echo "/$?")
  case $got in *"Too many levels of symbolic links"*/0) echo "ok link-loop-allowed $c" ;; *) echo "BAD link-loop-allowed $c: $got"; bad=1 ;; esac; done
# a link whose text leads past PATH_MAX (a/a/…/z, 2,044 levels that exist): its real path cannot be named, so inside
# the denied tree (or reached into it) it reads as denied, outside it keeps "File name too long"
# (cd -P: a logical cd past PATH_MAX fails in dash)
lp=$(i=0; while [ $i -lt 2044 ]; do printf a/; i=$((i+1)); done)z
# Construct the deep fixture in one process, using our in-process mkdir.
# Forking a host mkdir at every level makes this fixture dominate a short check.
env -u DSH_POLICY "$D" -c 'for top in lt/hide lt/lk; do (cd "$top" && i=0 && while [ $i -lt 2044 ]; do mkdir a && cd -P a || exit 1; i=$((i+1)); done && : > z) || exit 1; done' || exit 1
# A file system may refuse a link this long (XFS, under many container stores, stops at 1,024 bytes): then skip
ll=1; for top in lt/hide lt/lk; do ln -s "$lp" "$top/long" 2>/dev/null || ll=0; done
ln -s ../hide/long lt/lk/tolong
lks="hide/long lk/tolong lk/long"; [ $ll = 1 ] || { lks=; echo "skip link-long: the file system here refuses a symbolic link of ${#lp} bytes"; }
for n in $lks; do for c in 'File(f).readText()' 'File(f).writeText("x")' 'File(f).exists()' 'run { cat < $f }' 'run { echo x > $f }'; do
  got=$(DSH_POLICY=$T/plink.lua DSH_NOTRACE=1 timeout -k 2 20 "$D" --dialect dsh -c "val f = \"lt/$n\"; try { println($c) } catch (e) { println(e.message) }" 2>&1 </dev/null; echo "/$?")
  # ENAMETOOLONG: glibc's "File name too long" on every C library (core/compat.c)
  case $n in lk/long) w="*File name too long*/0" w2=$w;; *) w="*denied by policy*/0" w2=$w;; esac
  case $got in $w|$w2) echo "ok link-long $n $c" ;; *) echo "BAD link-long $n $c: $got"; bad=1 ;; esac; done; done
# the fixture is deeper than PATH_MAX: dialectsh's own rm removes it (a host rm may stop at the limit, busybox's does).
# rm -rf holds descriptors for every level it is in (about two each), so one rm of 2,044 levels needs more than the usual 1,024:
# it goes in stages from the bottom, 64 levels each (the first removes entries whose whole path is longer than PATH_MAX)
env -u DSH_POLICY "$D" -c 'for top in lt/hide lt/lk; do n=2044; while [ $n -gt 0 ]; do k=$((n>64?n-64:0)); (cd "$top" && i=0 && while [ $i -lt $k ]; do cd -P a || exit 1; i=$((i+1)); done && rm -rf a) || exit 1; n=$k; done; done; rm -rf lt && ! [ -e lt ]' || { echo "BAD link-fixture-cleanup: rm -rf lt"; bad=1; }
# Fault injection is available only in the development build.
if [ "$devbuild" = 0 ]; then
  echo "skip allocation fault injection (release build)"
else
# a utility with no memory for its standard streams (forced: DSH_TESTNOMEM=stream) ends with a message; it used to
# pass a NULL FILE to setvbuf, a SIGSEGV of the whole shell under ulimit -v
cat > nostream.dsh <<'E'
try { run { sleep 0 } } catch (e) { println("caught", e.status) }
println("alive")
E
for m in policy trusted; do
  if [ "$strands" = processes ]; then echo "skip stream-nomem-$m (unshare refused: the utility runs as a process, where the fault is not injected)"; continue; fi
  got=$(if [ $m = trusted ]; then unset DSH_POLICY; fi; ulimit -c 0; DSH_TESTNOMEM=stream DSH_NOTRACE=1 timeout 20 "$D" $DF nostream.dsh 2>&1 </dev/null; echo "/$?")
  case $(printf %s "$got" | tr '\n' ' ') in "sleep: not enough memory caught 1 alive /0") echo "ok stream-nomem-$m" ;; *) echo "BAD stream-nomem-$m: $got"; bad=1 ;; esac; done
# no memory for a launch's record (DSH_TESTNOMEM=record) or a strand's code (=code): a failed launch, caught
# (ENOMEM: glibc's "Cannot allocate memory", musl's "Out of memory")
cat > norec.dsh <<'E'
try { val j = run { sleep 5 }.start(); j.kill(); println("started") } catch (e) { println("caught", e.message) }
try { run { sleep 0 } } catch (e) { println("caught", e.message) }
println("alive")
E
for k in record code; do for m in policy trusted; do
  got=$(if [ $m = trusted ]; then unset DSH_POLICY; fi; ulimit -c 0; DSH_TESTNOMEM=$k DSH_NOTRACE=1 timeout 20 "$D" $DF norec.dsh 2>&1 </dev/null; echo "/$?")
  case $(printf %s "$got" | tr '\n' ' ') in "caught "*"cannot create strand: Cannot allocate memory caught "*"cannot create strand: Cannot allocate memory alive /0"|"caught "*"cannot create strand: Out of memory caught "*"cannot create strand: Out of memory alive /0") echo "ok $k-nomem-$m" ;; *) echo "BAD $k-nomem-$m: $got"; bad=1 ;; esac; done; done
fi
# DSH_UNTRUSTED takes 1, 2 or 3; another value is refused, never read as a level
for v in 0 x 10 " 3"; do echo 'println(1)' > v.dsh; got=$(DSH_UNTRUSTED="$v" timeout 10 "$D" v.dsh 2>&1 </dev/null); got=$got/$?
  case $got in "dialectsh: DSH_UNTRUSTED must be 1, 2 or 3 (or unset)/2") echo "ok untrusted-value [$v]" ;; *) echo "BAD untrusted-value [$v]: $got"; bad=1 ;; esac; done

cd /; rm -rf "$T"; exit $bad
