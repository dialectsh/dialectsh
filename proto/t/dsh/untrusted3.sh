#!/bin/sh
# SPDX-License-Identifier: MIT
# untrusted dsh, level 3 (spec/10-dsh.md "Untrusted dsh (level 3)"): the script in a state of its own with a memory cap,
# the runtime behind one bridge. Every level-2 case runs again at level 3, then the cases of level 3. t/dsh/untrusted3.sh [dsh]
H=$(realpath "$(dirname "$0")/../.."); D=${1:-$H/build/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; T=$(mktemp -d); cd "$T" || exit 1; bad=0
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
# the level-2 suite through a binary that asks for level 3
printf '#!/bin/sh\nexec "%s" --untrusted=3 "$@"\n' "$D" > d3; chmod +x d3
STRANDS_BIN=$D sh "$H/t/dsh/untrusted.sh" "$T/d3" > l2.out 2>&1 || bad=1; sed 's/^\(ok\|BAD\) /\1 level2 /' l2.out
grep -q '^ok' l2.out || { echo "BAD level2: no case ran"; bad=1; }
# u NAME WANT [ARGS]: the script on stdin runs with $DF; WANT is a case pattern of the output (both streams, file name cut, lines joined)/status
DF=--untrusted=3
# call traces are left out (DSH_NOTRACE); uu NAME WANT keeps them
NT=1
uu() { NT=; u "$@"; NT=1; }
# a release build has no lua dialect to refuse as trusted code: the name is unknown there (the session's own env is scrubbed, so DSH_TEST_LUA does not reach it)
LW='*trusted code*'; [ "$(env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(vp.libembedded()))' 2>/dev/null)" = true ] && LW="*unknown dialect 'lua'*"
u() { n=$1 want=$2; shift 2; cat > s.dsh; got=$(DSH_NOTRACE=$NT timeout 20 "$D" $DF s.dsh "$@" 2>&1 </dev/null); st=$?; got=$(printf %s "$got" | sed '/^  [ 0-9]* | /d'); got=$(printf %s "$got" | sed 's,[^ ]*s\.dsh:,s:,g' | tr '\n\t' '  ')/$st; case $got in $want) echo "ok $n";; *) echo "BAD $n: want '$want' got '$got'"; bad=1;; esac; }
# zu ZONE NAME WANT: u in the named zone, skipped where the system has no zone database for it (no tzdata)
zu() { tz=$1; shift; if [ -f "/usr/share/zoneinfo/$tz" ]; then TZ=$tz u "$@"; else cat > /dev/null; echo "skip $1 (no /usr/share/zoneinfo/$tz: install tzdata)"; fi; }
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
  $prefix "$D" $DF s.dsh </dev/null >o 2>&1 & p=$!
  sleep 0.6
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
# which level ran: a cycle cannot cross the bridge (level 3); level 2 finds it in toJson
cat > probe.dsh <<'E'
val l = [1]
l.add(l)
try { jq(l) { . } } catch (e) { println(if (e.message.contains("to cross")) "level3" else "level2") }
E
cat > p.lua <<'E'
R.hooks[1] = function(S, ev) if ev.kind == "exec" and ev.name == "rm" then return {deny = true} end end
E
{ cat p.lua; echo 'R.dshlevel = 3'; } > p3.lua; { cat p.lua; echo 'R.dshlevel = 5'; } > p5.lua
echo plain > ok1

# selection: --untrusted=3, or a policy that sets R.dshlevel = 3; a policy alone is level 2; children keep the level
u flag 'level3/0' < probe.dsh
DF=--untrusted; u flag-2 'level2/0' < probe.dsh
DF="--untrusted --untrusted=3 --untrusted"; u flag-rises 'level3/0' < probe.dsh
DF=; export DSH_POLICY
DSH_POLICY=$T/p.lua; u policy-default 'level2/0' < probe.dsh
DSH_POLICY=$T/p5.lua; u policy-bad '*R.dshlevel is 2 or 3*' < probe.dsh
DSH_POLICY=$T/p3.lua; u policy-level3 'level3/0' < probe.dsh
u policy-applies 's:1: rm: denied by policy/126' <<'E'
run { rm ok1 }
E
u task-policed 's:1: rm: denied by policy/126' <<'E'
task("default") { run { rm ok1 } }
E
u nested-policy 'level3/0' "$D" <<'E'
println(run { ${args[0]} probe.dsh })
E
unset DSH_POLICY; DF=--untrusted=3
u nested-run 'level3/0' "$D" <<'E'
println(run { ${args[0]} probe.dsh })
E
u nested-sh 'level3/0' "$D" <<'E'
println(sh(args[0]) { env -i "$1" probe.dsh })
E
u no-lua "$LW" "$D" <<'E'
run { ${args[0]} --dialect lua -c "print(vp)" }
E

# memory: the state has a cap; running out is an error of the script, and the shell goes on
u memory-string 'start s:3: not enough memory: the script is over its limit of 256 MiB/1' <<'E'
println("start")
var s = "x"
while (true) s = s + s
E
u memory-list 's: not enough memory: the script is over its limit of 256 MiB/1' <<'E'
val l = []
while (true) l.add("x".repeat(1000) + l.size)
E
u memory-map 's: not enough memory*/1' <<'E'
val m = [:]
var i = 0
while (true) { m[i] = i; i += 1 }
E
u memory-caught 'caught s:1: not enough memory* still 1/0' <<'E'
try { var s = "x"; while (true) s = s + s } catch (e) { println("caught", e) }
println(run { echo still }, sql { select 1 as x }[0].x)
E
u memory-task 's:3: not enough memory*/1' <<'E'
task("default") {
  var s = "y"
  while (true) s = s + s
}
E
printf 'var s = "x"\nwhile (true) s = s + s\n' > big.dsh
u memory-nested '*big.dsh:2: not enough memory* outer 1/0' "$D" <<'E'
try { run { ${args[0]} big.dsh } } catch (e) { println("outer", e.status) }
E
u memory-sql 'caught*/0' <<'E'
try { val rows = sql { with recursive c(x) as (select 1 union all select x + 1 from c limit 20000000) select x, 'some text to fill memory' as t from c } } catch (e) { println("caught", e) }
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
u cycle 's:3: a value is too large or too deep to cross to the runtime/1' <<'E'
val l = [1]
l.add(l)
sql { select ${l} }
E
u too-large '*too large or too deep*/1' <<'E'
val l = (0 until 1100000).map { it }
println(jq(l) { length })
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

# callbacks: the runtime calls the script's functions, which run in its state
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
# a fiber's bridge fails on a too deep argument inside a test body; the next bodies are callbacks again (t/usand.sh: ce)
u fiber-bridge-fails 'caught true ok one 20000 ok two BAD three: s:6: false: exit status 1 4 ok four BAD: 4 tests, 1 failed/1' test <<'E'
fun deep(n) = if (n == 0) [:] else [a: deep(n - 1)]
test("one") { val a = async { jq(deep(30)) { length } }
  try { a.await() } catch (e) { println("caught", e.message.contains("too deep")) } }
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
DF=--untrusted=3
# a record keeps its declaration (equality) and its var fields at level 3 (a throw out of a lambda the runtime called; no
# ordinary path carries a record through the bridge today, its encoding keeps both all the same)
u record-bridge "P(x=1, y=2) true P(x=1, y=3) s:6: P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …)/1" <<'E'
data class P(val x, var y)
try { re { a }.replace("a") { throw P(1, 2) } } catch (v) {
println(v, v == P(1, 2))
v.y = 3
println(v)
v.x = 1 }
E
# a stepped range crosses the bridge with its step
u range-step-bridge "10 downTo 0 step 4 \\[10, 6, 2] 3/0" <<'E'
try { re { a }.replace("a") { throw 10 downTo 0 step 4 } } catch (v) { println(v, v.toList(), v.size) }
E
# try as a value at level 3
u try-value3 "-1 hi/0" <<'E'
println(try { "x".toInt() } catch (e) { -1 }, try { run { echo hi } } catch (e) { "no" })
E
# a stack overflow names the line where the stack ran out, at level 3 too
u overflow-line3 "start s:2: too many nested calls (stack overflow); does a function call itself without end?/1" <<'E'
println("start")
fun f(n) = f(n + 1) + 1
println(f(0))
E
# exit passes try and runs finally, as at level 2; a thrown false is caught
u exit-runs-finally3 "caught false fin/3" <<'E'
try { throw false } catch (e) { println("caught", e) }
try { exit(3) } finally { println("fin") }
E
# toRegex at level 3
u to-regex3 "true 2/0" <<'E'
println("a.c".toRegex().matches("abc"), "E|W".toRegex().findAll("E x W").size)
E
# list edits at level 3
u list-edit3 "\\[5, 1, 2] <1>-<2> \\[a: 1, b: 2]/0" <<'E'
val l = [1, 2]
l.add(0, 5)
println(l, [1, 2].joinToString("-") { "<$it>" }, [b: 2, a: 1].toSortedMap())
E
# method arity at level 3 (the runtime's text comes over the bridge)
u arity3 "contains takes one argument, not 2/0" <<'E'
try { println("abc".contains("B", true)) } catch (e) { println(e.message) }
E
# onExit is refused at level 3, before the script starts: after a signal an untrusted
# script gets no more time; a string that spells the call is not refused
u onexit-l3 "s:2: onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal)/2" <<'E'
println("before")
onExit { println("x") }
E
u onexit-l3-text "__d.onExit(/0" <<'E'
println("__d.onExit(")
E
# exact numbers cross the bridge as they are, and the host's boundaries see them (spec/10-dsh.md "Numbers")
# the exact reader (lib/pure/numtext.lua) loads in the script's state too; exact comparison and wide sums
u numbers-exact-compare-l3 'true 1 false 3000000000000000000/0' <<'E'
val x = 1 / 1073741824
println(x.toString().toRational() === x, "10000000000000000000/10000000000000000000".toRational(), 9007199254740993 == 9007199254740993.toDouble(), [3000000000000000000, 3000000000000000000].average())
E
u exact-bridge '0.5 1/3 0.25 \[0.25\] true sql: the fraction 1/3 has no decimal form, so it cannot be a parameter (SQLite has integers and REAL); write x.decimal(n), x.toDouble(), or x.toString() for TEXT 1/3 has a fraction part, so it is not a command argument (an exact number, as ?/? gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or "%.2f".format(x); for an integer a.floorDiv(b) or x.roundToInt() toJson: 1/3 has no decimal form; round it: x.decimal(n), or x.toDouble() ok/0' <<'E'
val h = 1 / 2
val t = 1 / 3
sleep(1 / 100)
println(h, t.toString(), run { echo ${(h * h).toDouble()} }, [h * h].toJson().parseJson(), sql { select ${h.toDouble()} as x }[0].x == h)
try { sql { select ${t} } } catch (e) { println(e.message) }
try { run { echo $t } } catch (e) { println(e.message) }
try { [t].toJson() } catch (e) { println(e.message) }
println("ok")
E

# a wide fraction (a box) crosses the bridge by value and is rebuilt canonical on the other side
u exact-wide-bridge '100.017117585 true true \[100.017117585: x\] true 100/0' <<'E'
val kg = 220.5 * 0.45359237
val m = [:]
m[kg] = "x"
sleep(1 / 4611686018427387903)
println(kg, sql { select 1 as one }[0].one == 1, [kg].toJson().parseJson()[0] is Rational, m, m.keys[0] === kg, run { echo ${kg.roundToInt()} }.text())
E

# the Int edges and wide Rationals cross the bridge by value: SQL rows, JSON, keys, sorting (rebuilt canonical)
u int64-bridge 'true true 4611686018427387904 9223372036854775807 9223372036854775807 \[-9223372036854775808, 4611686018427387904, 9223372036854775807\] true w t m 2 \[-9223372036854775808, -0.5, 1/3, 9223372036854775807/9223372036854775806, 4611686018427387904, 9223372036854775807\] \[9223372036854775807, 1/3, -0.5, -9223372036854775808\] 2 x-9223372036854775808 4611686018427387904 \[-9223372036854775808, -9223372036854775807, -9223372036854775806\] \[9223372036854775805, 9223372036854775806, 9223372036854775807\] a b 2 true false/0' <<'E'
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

# a SQL row keeps knowing its columns after the bridge
u row-cols-bridge "5 the row has no column 'totl' (it has total); r\\[\"totl\"\\] gives null for a column that may be missing/0" <<'E'
val db = sqlite.memory()
val r = sql(db) { select 5 as total }[0]
println(r.total)
try { println(r.totl) } catch (e) { println(e.message) }
E

# named groups cross the bridge as a record (design note item 4)
u re-named-l3 "2026 null Groups has no property 'x'; the pattern names y, d 11/2026/0" <<'E'
val m = re { (?<y>\d{4})(-(?<d>\d\d))? }.find("2026")
println(m.named.y, m.named.d)
try { m.named.x } catch (e) { println(e.message) }
println(re { (?<y>\d{4})-(?<m>\d\d) }.replace("2026-11") { "${it.named.m}/${it.named.y}" })
E
# dates at level 3: the calendar runs in the script's state, now() and the local offset cross the bridge
u dates-l3 "2026-11-29T09:15:00.125Z true 25/0" <<'E'
println("2026-11-29T10:15:00.125+01:00".toEpoch().utcText(), now() > 1764000000, now().floorDiv(1).localText().length)
E
# CSV rows are strict at level 3 too (the cols flag crosses the bridge)
u csv-l3 "Ann 2 the row has no column 'x' (it has name, n); r\\[\"x\"\\] gives null for a column that may be missing/0" <<'E'
val r = "name,n\nAnn,2\n".parseCsv()
println(r[0].name, r[0].n)
try { r[0].x } catch (e) { println(e.message) }
E
# a captured job at level 3: the job is a handle, its answers cross the bridge
u job-capture-l3 "s:1: .capture() is not available to an untrusted script yet (its files would grow outside the policy); read the output as it comes: for (line in run { … }), or wait for it: run { … }.result()/1" <<'E'
val a = run { sh -c "echo one; echo warn >&2" }.capture().start()
println(a.text())
E
u text-eq-number-l3 "'==' compares the text \"0\" with the number 0*/0" <<'E'
val rows = "qty\n0\n".parseCsv()
try { rows.filter { it.qty == 0 } } catch (e) { println(e.message) }
E
zu Europe/Berlin dates-local-l3 "2026-10-25T00:30:00Z 2026-03-29T00:30:00Z 1970-01-01T01:00:00+01:00 CET/0" <<'E'
println("2026-10-25 02:30:00".toEpochLocal("earlier").utcText(), "29/Mar/2026:01:30:00 +0100".toEpoch("%d/%b/%Y:%H:%M:%S %z").utcText(), 0.offsetText("+01:00"), 0.localText("%Z"))
E
u dash-maybe-l3 "<a><b><--v>/0" <<'E'
var flag: String? = null
run { printf '<%s>' a --${flag?} b }
flag = "v"
run { printf '<%s>' --${flag?} }
E
u it-no-argument-l3 "s:2: this lambda uses it, but was called with no argument*/1" <<'E'
fun twice(f) { f(); f() }
["a"].forEach { twice { println("item $it") } }
E
u text-plus-number-l3 "'+' joins the text \"8\" with 1*'+' joins the text \"8\" with 1*81 81 xnull x/0" <<'E'
val n = run { echo 8 }
try { println(n + 1) } catch (e) { println(e.message) }
try { println("8" + 1) } catch (e) { println(e.message) }
println("8" + 1.toString(), "$n${1}")
val x = null
println("x" + x.toString(), "x" + (x ?: ""))
E
u task-input-l3 "s:2: task build: the inputs nosuch9/*.cc match no file/1" build <<'E'
run { touch out9.txt }
task("build", inputs = ["nosuch9/*.cc"], outputs = ["out9.txt"]) { }
E
u job-pool-l3 "b c: sleep: timed out after 0.3 s a/0" <<'E'
val a = run { sleep 0.5 }.start()
val b = run { sleep 0.1 }.start()
val c = run { sleep 5 }.timeout(0.3).start()
val pool = [a, b, c]
while (pool.isNotEmpty()) { val j = waitAny(pool); pool.remove(j); try { j.wait(); println(if (j === a) "a" else "b") } catch (e) { println("c: ${e.message}") } }
E
# a regex replace with a lambda splices by match positions, which count characters
u replace-chars "a<éé>b<é> 4/0" <<'E'
println(re { é+ }.replace("aéébé") { "<" + it.value + ">" }, re { x }.find("héé x").start)
E
# Unicode case at level 3 (the table crosses as a library)
u case-unicode "ÜBER SS οδος/0" <<'E'
println("über ß".uppercase(), "ΟΔΟΣ".lowercase())
E
# whitespace and key spelling
u trim-map-l3 "1 true s:3: the map has the key \"1\" (text), not 1 (a number); look it up as k.toString()/1" <<'E'
println(" x".trim().length, "　".isBlank())
val m = ["1": 2]
println(m[1])
E
# a range and a loop refuse what would be skipped quietly
u range-loop-l3 "true s:3: the list changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: for (x in l.toList())/1" <<'E'
println(3 in 1..5)
val l = [1, 2]
for (x in l) l.remove(x)
E
# At level 3 a signal skips finally, even though exit() runs it.
k signal-l3 1500 <<'E'
try { println("ready"); sleep(10) } finally { println("cleanup") }
E
[ "$(cat o)" = ready ] && echo "ok signal-skips-finally-l3" || { echo "BAD signal-skips-finally-l3: $(cat o)"; bad=1; }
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

# spec/16 WP0a across the bridge: the options box, Bytes as a tagged string, a Sequence kept in the script's state, the stubs
u l3-options '<1|2> a b  the b/0' <<'E'
task("a") { println("a") }
task("b", deps = ["a"], desc = "the b") { println("b") }
println([1, 2].joinToString(separator = "|", prefix = "<", postfix = ">"))
E
u l3-options-run '<1|2>/0' <<'E'
println([1, 2].joinToString(separator = "|", prefix = "<", postfix = ">"))
E
u l3-task-unknown "s:1:11: task has no option 'after'; its options are deps, inputs, outputs, desc [[]D8]/2" <<'E'
task("a", after = ["b"]) { }
E
u l3-bytes 'héllo 6 Bytes(size=6)/0' <<'E'
val b = "héllo".toBytes()
println(run { cat }.input(b).text(), b.size, b)
E
u l3-bytes-word 's:2: Bytes is not a command argument*/1' <<'E'
val b = "x".toBytes()
run { echo $b }
E
u l3-sequence '[[]2, 4] s:3: a Sequence is not a command argument*/1' <<'E'
val s = (1..2).asSequence().map { it * 2 }
println(s.toList())
run { echo ${[1].asSequence()} }
E
u l3-task-value 'ran/0' default <<'E'
task("default") { println("ran"); [1].asSequence() }
E
u l3-stubs 'function []/0' <<'E'
println(awaitAll)
println(awaitAll([]))
E

# a signal ends a transaction block at level 3, where no finally runs: the trusted side owns the database and closes it,
# which rolls the transaction back (no hot journal is left)
DF=--untrusted=3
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

# x in ($xs) at level 3: the IN lists of a block hold at most 100,000 values together, checked before the bridge
# (whose million nodes a list of about 500,000 would fill) with the IN message; level 2 keeps 1,000,000 (spec/16 §6.7)
u sql-in-limit3 '1 1 s:3: sql: a list of 100001 values in IN ( ) is more than 100000, the limit at level 3; put them in a table (a temp table) and join it s:5: sql: the 2 IN ( ) lists of the block hold 120000 values together, more than 100000, the limit at level 3; put them in a table (a temp table) and join it 1/0' <<'E'
val xs = (1..100000).toList()
println(sql { select count(*) from (select 1) where 5 in ($xs) }.scalar(), sql { select 1 as a where 99999 in ($xs) }.one().a)
try { sql { select 1 where 1 in (${(1..100001).toList()}) } } catch (e) { println(e) }
val h = (1..60000).toList()
try { for (r in sql { select 1 where 1 in ($h) and 2 in ($h) }) println(r) } catch (e) { println(e) }
println(sql { select 1 as a where 1 in ($h) and 2 not in (${[]}) }.one().a)
E
DF=--untrusted
u sql-in-limit2 '1/0' <<'E'
println(sql { select count(*) from (select 1) where 1 in (${(1..100001).toList()}) and 2 in (${(1..400000).toList()}) }.scalar())
E
DF=--untrusted=3
# the fast paths of 'in', '%', templates, '<' and string '+' in the script's state
u fast-in-list3 "true|true|false|false|true|true|false|true|true|false|false|true|true E:'in' compares the text \"2\" with the number 2|E:'in' compares the text \"3\" with the number 3|false|true|E:contains() compares the text \"2\" with the number 2 false|true|true|true|false|false/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(",") } }
val nan = 0.0.toDouble() / 0.0.toDouble()
val xs = [1, "a", 2.0, null, true, [1], 1 / 2, nan, 4611686018427387903, "2x"]
println([1, 2, 3, 0, 4611686018427387903, "a", "b", null, true, false, nan, 0.5, [1]].map { v -> t { v in xs } }.joinToString("|"))
println([t { "2" in [1, 2] }, t { 3 in ["1", "3"] }, t { 3 in ["1", "x"] }, t { 3 in ["3", 3] }, t { [1, "2"].contains(2) }].joinToString("|"))
println([t { 9007199254740993 in [9007199254740992.0] }, t { 9007199254740992 in [9007199254740992.0] }, t { 7 in [7.0] }, t { 0 in [-0.0] }, t { "x" in [nan, null] }, t { 1 in [] }].joinToString("|"))
E
u fast-ops3 "1|-1|E:division by zero|E:'%' takes integers (it is Kotlin's rem)|1 a7b-3|x0.5y2.5|E:1/3 is a fraction with no decimal form|E:\${nul} is null false|true|true|E:'<' compares two numbers or two strings 1010|E:'+' joins the text \"10\" with 7|ab7|70.5/0" <<'E'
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
uu fast-in-trace3 "2 s:1: 'in' compares the text \"3\" with the number 3, which differ in dialectsh script (text is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"3\"   at look s:1)   at walk s:2)   at s:4/1" <<'E'
fun look(xs, i) { return i in xs }
fun walk(xs) { var c = 0; for (i in 0 until 5) { if (look(xs, i)) c = c + 1 }; return c }
println(walk([1, 2]))
println(walk(["9", "3"]))
E

cd /; rm -rf "$T"; exit $bad
