# SPDX-License-Identifier: MIT

# structured error values
t error-value "< s:1: division by zero> division by zero 1 error true/0" <<'E'
try { val x = 1 / 0 } catch (e) { println("< " + e + ">", e.message, e.line, e.kind, e.file.endsWith(".dsh")) }
E
t error-command "false: exit status 1 1 command 1/0" <<'E'
try { run { false } } catch (e) { println(e.message, e.status, e.kind, e.line) }
E
t error-thrown-kept "mine P(x=1) 3/0" <<'E'
data class P(val x)
try { throw "mine" } catch (e) { println(e) }
try { throw P(1) } catch (e) { println(e) }
try { throw [code: 3] } catch (e) { println(e.code) }
E
t error-rethrow "s:2: division by zero/1" <<'E'
try {
  val y = 1 / 0
} catch (e) {
  throw e
}
E
# a rethrown error keeps its record (kind, format, typed catch)
t error-rethrow-kind "parse json 1 io/0" <<'E'
try { try { "x".parseJson() } catch (e) { throw e } } catch (e) { println(e.kind) }
try { try { "x".parseJson() } catch (e) { throw e } } catch (e: ParseFailure) { println(e.format, e.docLine) }
try { try { File("/nonexistent/x").readText() } catch (e) { throw e } } catch (e: IOFailure) { println(e.kind) }
E
t error-rethrow-parse-uncaught "s:1: parseJson: line 1, column 1: unexpected 'x'/1" <<'E'
try { "x".parseJson() } catch (e) { throw e }
E
t sealed-class-hint "s:1:1: dialectsh script has no 'sealed class': its only classes are data classes (data class P(val x:"\
" Int)); for variants give one a field naming its kind and branch with when [D2]/2" <<'E'
sealed class X
E
t error-not-string "s:1: Error has no method 'contains'; an Error is not a string: write e.message.contains(…)/1" <<'E'
try { 1 / 0 } catch (e) { println(e.contains("zero")) }
E

# is, typed catch
t is-kinds "Int Rational Double String Boolean List Map Range Function P other  true false true false true true false true P"\
" 5 Error division by zero cmd 1 outer plain/0" <<'E'
data class P(val x)
data class Q(val x)
val vals = [1, 2.5, 2.5.toDouble(), "s", true, [1], [a: 1], 1..2, { it }, P(1), null]
for (v in vals) {
  val k = when (v) {
    is Int -> "Int"
    is Rational -> "Rational"
    is Double -> "Double"
    is String -> "String"
    is Boolean -> "Boolean"
    is List -> "List"
    is Map -> "Map"
    is Range -> "Range"
    is Function -> "Function"
    is P -> "P"
    else -> "other"
  }
  print(k + " ")
}
println()
println(P(1) is P, P(1) is Q, P(1) !is Q, null is Any, null is String?, 1 is Number, P(1) is Map, "x" is Any)
fun f(n) {
  try {
    if (n == 0) throw P(5)
    if (n == 1) val z = 1 / 0
    if (n == 2) run { false }
    throw "plain"
  } catch (e: P) {
    return "P " + e.x
  } catch (e: Error) {
    return "Error " + e.message
  } catch (e: CommandFailure) {
    return "cmd " + e.status
  }
}
println(f(0), f(1), f(2))
try { println(f(3)) } catch (e) { println("outer", e) }
E
t is-hoisted "true/0" <<'E'
println(mk() is P)
fun mk() = P(1)
data class P(val x)
E
t is-unknown "s:1:14: 'Foo' is not a kind; is takes String, Int, Rational, Double, Number, Boolean, List, Map, Range, Function,"\
" Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response, Bytes, Sequence,"\
" File, Table, TableStream, Row, Any or a data class [D5]/2" <<'E'
println(1 is Foo)
E
t is-generic "s:1:18: is checks the kind only: write is List [D2]/2" <<'E'
println(1 is List<Int>)
E
t catch-unreached "s:1:23: this catch is never reached: the catch above it has no kind and takes every error [D27]/2" <<'E'
try { } catch (e) { } catch (e: Error) { }
E
t is-local-class "true false/0" <<'E'
fun f() { data class L(val a)
return L(1) }
data class L(val a)
println(f() is Any, f() is L)
E

# Interactions between expression forms, control flow and existing operations.
t record-index "P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …) P has no property 'extra' P"\
" has no property 'zz' 1 an Error cannot be changed; throw a new value instead/0" <<'E'
data class P(val x)
val p = P(1)
try { p["x"] = 99 } catch (e) { println(e.message) }
try { p["extra"] = "new" } catch (e) { println(e.message) }
try { println(p["zz"]) } catch (e) { println(e.message) }
println(p["x"])
try { val z = 1 / 0 } catch (e) { try { e["message"] = "forged" } catch (e2) { println(e2.message) } }
E
t is-chain "true/0" <<'E'
data class P(val x)
println(P(1) is P is Boolean)
E
t is-local-before "s:3:16: 'Q' is used before its definition on line 4; a class in a block exists from its definition on [D26]/2" <<'E'
data class Q(val a)
fun f(v) {
  val r = v is Q
  data class Q(val a)
  return r
}
E
t is-later-val-plain "caught/0" <<'E'
try { val z = 1 / 0 } catch (e: Error) { println("caught") }
val Error = "x"
E
t is-later-val-body "s:2:5: 'Int' is used as a kind above (line 1); a top-level val of that name would take its place there: choose another name [D3]/2" <<'E'
fun g() = 1 is Int
val Int = 2
E
t is-shadowed-kind "s:2:14: 'Int' is a val here, not the kind Int; choose another name for it [D5]/2" <<'E'
val Int = 2
println(1 is Int)
E
t caught-overflow-place "s 1 true/0" <<'E'
fun r(n) = r(n + 1) + 1
try { r(0) } catch (e) { println(if (e.file.endsWith(".dsh")) "s" else e.file, e.line, e.message.startsWith("too many nested calls")) }
E
t luaerr-names "'end' is null, not a function 'cb' is null, not a function a P is not a function/0" <<'E'
var end = null
try { end() } catch (e) { println(e.message) }
val cb = null
fun f(cb = cb) { cb() }
try { f() } catch (e) { println(e.message) }
data class P(val x)
try { P(1)() } catch (e) { println(e.message) }
E
t rethrow-command "s:2: false: exit status 1/1" <<'E'
fun f() {
  run { false }
}
try { f() } catch (e) {
  throw e
}
E
t return-in-value-if "s:3:18: no return inside an if used as a value; write it as a statement whose branches return, or give"\
" null and test it: val x = (if (…) … else null) ?: return [D17]/2" <<'E'
fun f(c) {
  val x = if (c) {
    try { if (c) return 1 } catch (e) { }
    2
  } else 3
  return x
}
E

# value if/when as statements, literal fast paths: same results, same errors
t value-if-places "1 big 10 [5, 12] [k: 2] pos neg zero a big c 4 one many p n hi/0" <<'E'
val a = if (true) 1 else 2
var b = when (a) { 1 -> "one"; else -> "other" }
b = if (a > 0) { val t = a * 10; "big " + t } else "small"
val l = [1, 2]
l[0] = if (a == 1) 5 else 6
l[1] += if (a == 1) 10 else 20
val m = [k: 0]
m.k = when { a > 5 -> 1; a > 0 -> 2; else -> 3 }
fun f(x) = if (x > 0) "pos" else if (x < 0) "neg" else "zero"
fun g(x) { return when (x) { 1 -> "a"; else -> if (x > 5) "big" else "c" } }
val x = 3
fun h() { val x = if (x > 2) x + 1 else 0
return x }
val lam = { n -> if (n > 1) "many" else "one" }
fun tr(n) { try { return if (n > 0) "p" else "n" } catch (e) { return "e" } }
val r = if (true) run { echo hi } else "no"
println(a, b, l, m, f(1), f(-1), f(0), g(1), g(9), g(2), h(), lam(1), lam(3), tr(1), tr(-1), r)
E
t fast-path-errors "9223372036854775807 $OV '+' $OVT $OV '-' $OVT a1 3.5 3.5 -1 '-' needs numbers, not a string '<' compares"\
" two numbers or two strings, not null and an integer true false true '<' compares two numbers or two strings, not a string and an integer/0" <<'E'
var x = 9223372036854775806
x += 1
println(x)
try { x += 1 } catch (e) { println(e.message) }
var y = -9223372036854775807
try { y = y - 2 } catch (e) { println(e.message) }
var s = "a"
println(s + 1, 2.5 + 1, 7.5.toDouble() % 4, -7 % 3)
try { s -= 1 } catch (e) { println(e.message) }
val n = null
try { println(n < 3) } catch (e) { println(e.message) }
println("b" < "c", 3 < 2.5, 2.5 > 2)
try { println(s < 3) } catch (e) { println(e.message) }
E

# counted fences
t fence-counted "true } }}} a/0" <<'E'
println(sh {{{ echo "${HOME}}" | wc -c }}}.text().trim() != "")
println(awk {{ BEGIN { x = "}"; print x } }})
val t = sh {{{{ printf '%s' '}}}' }}}}.text()
println(t)
println(sh {{ echo a }}.text().trim())
E
t fence-early "s:1:19: the sh {{ … }} ended here, at the first }}, and another follows on this line; the text holds }}: write"\
" {{{ … }}} (one brace more than the text has in a row) [D1]/2" <<'E'
sh {{ echo "${HOME}}" }}
E
t fence-unfinished "s:1:4: unfinished sh {{{ … }}} [D1]/2" <<'E'
sh {{{ echo a
E

# more than 200 top-level names: past the 150th they are fields of a chunk table
"$D" --dialect lua -c 'for i = 0, 249 do print("val v"..i.." = "..i) end
print("fun f() = v10 + v249")
print("println(f(), v0, v249)")' | t many-names-hoisted "259 0 249/0"
"$D" --dialect lua -c 'for i = 0, 249 do print("var v"..i.." = "..i) end
print("v249 += 1")
print("println(v0, v249)")' | t many-names "0 250/0"
"$D" --dialect lua -c 'print("println(early())")
for i = 0, 229 do print("val v"..i.." = "..i) end
print("fun early() = v229")' | t many-names-ready "s:1: 'early' is called before line 231 has run: it uses 'v229', which gets its value there/1"
# a function without parameters has one of its own, unused, for call traces (lib/dsh/emit.lua FN.hide)
"$D" --dialect lua -c 'print("fun big() {")
for i = 0, 209 do print("  val v"..i.." = "..i) end
print("  return v0 }")
print("println(big())")' | t many-names-function "s:201: too many names in one function (more than 200); split it into smaller functions/2"

# task options by name, checked when compiled
t task-opt-typo "s:1:11: task has no option 'dpes'; its options are deps, inputs, outputs, desc [D8]/2" <<'E'
task("b", dpes = ["a"]) { }
E
t task-opt-map "s:1:5: task takes 1 argument and its options by name: task(\"name\", deps = [\"a\"]) { … } [D8]/2" <<'E'
task("b", [deps: ["a"]]) { }
E
t test-opt "s:1:11: test has no option 'desc'; it takes none [D8]/2" <<'E'
test("x", desc = "y") { }
E

# a value where SQLite needs a name
t sql-name-from "s:2:29: a value here stands where SQLite needs a name (a table, column or alias); values are bound, never"\
" pasted into the SQL: write the name in the block [S5]/2" <<'E'
val t = "x"
println(sql { select * from $t })
E
t sql-name-order "s:2:38: a value here stands where SQLite needs a name (a table, column or alias; ordering by a bound value"\
" orders by a constant); values are bound, never pasted into the SQL: write the name in the block [S5]/2" <<'E'
val c = "a"
println(sql { select 2 as a order by ${c} })
E
t sql-values-ok "[[a: 2, b: 3, c: qx]]/0" <<'E'
val n = 2
val s = "q"
println(sql { select $n as a, ${n + 1} as b, $s || 'x' as c where $n > 1 limit $n })
E

# small prelude gaps
t prelude-gaps-r "0369 54321 1062 0 until 10 step 3 4 0 9 true false [0, 3, 6, 9] 5 0 [] [0, 6, 12, 18] 10 true true false"\
" 0:3 1:2 2:1  step needs a positive integer, not 0 step follows a range (a..b step k), not an integer 4 downTo 1 step 2/0" <<'E'
for (i in 0..10 step 3) print(i)
println()
for (i in 5 downTo 1) print(i)
println()
for (i in 10 downTo 0 step 4) print(i)
println()
val r = 0 until 10 step 3
println(r, r.size, r.first, r.last, 9 in r, 8 in r, r.toList(), (5 downTo 1).size, (1..0).size, (5 downTo 6).toList())
println(r.map { it * 2 }, (1..4).sum(), 1..3 == 1..3, (0..9 step 3) == (0..9 step 3), (0..9 step 3) == (0..9))
for ((i, x) in (3 downTo 1).withIndex()) print("$i:$x ")
println()
try { println(1..5 step 0) } catch (e) { println(e.message) }
try { println(3 step 1) } catch (e) { println(e.message) }
fun f() = 4 downTo 1 step 2
println(f())
E
t prelude-gaps-m2 "2 2.5 1 5 1.5 1024 1.4142135623730951 -1 1/3 pow(2, 64) is too large to keep exactly; for an approximate"\
" value: pow(2.toDouble(), 64) $OV 'abs' $OVT pow of an exact number needs an integer exponent, not 0.5; for a root write"\
" pow(x.toDouble(), 0.5) 3 1 bb 6 4 100 max of an empty list; check isEmpty() first true null an env cannot be indexed min"\
" takes two numbers; for a list write xs.min()/0" <<'E'
println(abs(-2), abs(2.5), min(1, 5), max(1, 5), max(1.5, 1), pow(2, 10), pow(2.toDouble(), 0.5), pow(-1, 9223372036854775807), pow(3, -1).toString())
try { println(pow(2, 64)) } catch (e) { println(e.message) }
try { println(abs(-9223372036854775807 - 1)) } catch (e) { println(e.message) }
try { println(pow(2, 0.5)) } catch (e) { println(e.message) }
println([3, 1, 2].max(), [3, 1, 2].min(), ["bb", "a"].maxBy { it.length }, [1, 2].sumOf { it * 2 }, (1..4).count(), (1..100).size)
try { println([].max()) } catch (e) { println(e.message) }
println(env["HOME"] != null, env["NOPE_X"])
env["DSH_T25"] = "v"
try { println(env[1]) } catch (e) { println(e.message) }
try { println(min(1, 2, 3)) } catch (e) { println(e.message) }
E
t prelude-gaps-tc "3 P(x=1, y=2) [1, 2]/0" <<'E'
fun f(a, b,) = a + b
data class P(
  val x,
  val y,
)
println(f(1, 2,), P(1, 2,), [1, 2,])
E

# Additional syntax and member-access diagnostics.
t map-key-list "s:2: a map key is a string, number or Boolean, not a list; for a list, a joined string can be the key: k.joinToString(\",\")/1" <<'E'
val m = [:]
m[[1]] = 2
E
t print-cycle "[1, […]] [a: 1, b: […]] [[1], [1]] [1, […]]/0" <<'E'
val l = [1]
l.add(l)
val m = [a: 1]
m.b = m
val s = [1]
println(l, m, [s, s], "$l")
E
t e15-printf "s:1:16: '\\' before 'n'; write \\\\ for a backslash or use single quotes: printf '…\\n' passes \\n to printf as"\
" typed (in \"…\" dialectsh would read it as a line end, sh as a backslash and n) [E15]/2" <<'E'
run { printf "a\n" }
E

# value if/when targets, list + string, first { }, selectors, fences, messages, keys
t r7-1b_nested "10 20 3 5 5/0" <<'E'
fun f(a, b) {
  val r = if (a) { val y = if (b) 1 else 2; y * 10 } else if (b) 3 else { val r = 4; r + 1 }
  return r
}
println(f(true, true), f(true, false), f(false, true), f(false, false))
var z = 0
for (i in 0..3) { z = when (i) { 0 -> 5; 1 -> { val z = 2; z + 1 }; else -> z + 1 } }
println(z)
E
t r7-1_shadow "7 20 4/0" <<'E'
fun f() {
  val r = if (true) { val r = 5; 7 } else 0
  return r
}
println(f())
var x = 1
x = if (true) { val x = 10; x * 2 } else 0
println(x)
fun g() {
  var t = 0
  t = when { true -> { val t = 3; t + 1 }; else -> 0 }
  return t
}
println(g())
E
t r7-2b_oporder "6 ab/0" <<'E'
var s = 1
fun bump(): Int { s = 100; return 5 }
s += if (true) bump() else 0
println(s)
var t = "a"
t += when { t == "a" -> "b"; else -> "c" }
println(t)
E
t r7-2_order "[0, 2, 0, 0] [0, 2, 0, 0]/0" <<'E'
var n = 0
fun next(): Int { n += 1; return n }
val a = [0, 0, 0, 0]
a[next()] = next()
println(a)
n = 0
val b = [0, 0, 0, 0]
b[next()] = if (true) next() else 0
println(b)
E
t r7-3_liststr "[a, 1] [a, b]/0" <<'E'
val names = ["a"]
println(names + 1)
println(names + "b")
E
t r7-4_first "2 2 2 null 4 first { }: no element matches/0" <<'E'
println([1, 2, 3].first { it > 1 })
println([1, 2, 3].first { it > 1 }, [1, 2, 3].last { it < 3 }, [1].firstOrNull { it > 5 }, [4].first())
try { [1].first { it > 5 } } catch (e) { println(e.message) }
E
t r7-5_selector "false, true null, null s:3: minBy { }: the selector gave null, and a key is a number, a string or a list of"\
" them; give a key for every element (it.x ?: 0), or filter first/1" <<'E'
println([1, 2].joinToString(", ") { it > 1 })
println([1, 2].joinToString(", ") { null })
println([1, 5, 7].minBy { if (it == 1) null else it })
println([5, 3, 4].minBy { false })
E
t r7-7_fence "hi/0" <<'E'
if (true) { if (true) { sh {{ echo hi }} }}
E
t r7-8_leak "take needs a count (an integer, 0 or more), not a drop needs a count (an integer, 0 or more), not null format:"\
" value 1 is a string; %d needs a number: convert it first (x.toInt(), x.toRational(), x.toDouble())/0" <<'E'
try { println([1, 2].take("a")) } catch (e) { println(e.message) }
try { println([1, 2].drop(null)) } catch (e) { println(e.message) }
try { println("%d".format("x")) } catch (e) { println(e.message) }
E
t r7-9_fnkey "s:2: a map key is a string, number or Boolean, not a function/1" <<'E'
val f = { it }
val m = [(f): 1]
println(m)
println(m.toJson())
E
"$D" --dialect lua -c 'for i = 0, 100 do print("val v"..i.." = "..i) end
local nums = {} for j = 0, 59 do nums[#nums+1] = tostring(j) end
local entries = {} for i = 0, 59 do entries[#entries+1] = "k"..i..": ["..i..", [a: ["..table.concat(nums, ", ").."]]]" end
print("val m = ["..table.concat(entries, ", ").."]")
print("println(m.size, v100)")' | t r7-6_spill "60 100/0"
# a destructuring across the 100th top-level name (a local, then a field of __g)
"$D" --dialect lua -c 'for i = 1, 99 do print("val v"..i.." = "..i) end
print("val (a, b, c) = [10, 20, 30]")
print("var (x, y) = [1, 2]")
print("x += 1")
print("println(a, b, c, x, y, v99)")' | t spill-destructure "10 20 30 2 2 99/0"
# for with any number of names
t for-destructure-many "5 7 x 1 s:5: cannot take 5 values from a list of 4/1" <<'E'
data class P(val a: Int, val b: Int, val c: Int, val d: Int, val e: Int, val f: Int)
for ((a, b, c, d, e) in [[1, 2, 3, 4, 5]]) { println(e) }
for ((a, b, c, d, e, f) in [P(1, 2, 3, 4, 5, 6)]) { println(a + f) }
for ((k, v) in [x: 1]) { println(k, v) }
for ((a, b, c, d, e) in [[1, 2, 3, 4]]) { println(e) }
E

# the examples run (the tour points to them)
got=$(timeout 30 "$D" "$H/examples/tour.dsh" 2>&1); st=$?
case $st:$got in 0:*"Point(x=1, y=2, label=) true Point(x=1, y=5, label=) [other, other, point]"*"42 -1 [10, 5, 0]"*"hello  say hello"*) echo "ok tour";; *) echo "BAD tour: $st $got"; bad=1;; esac

# try as a value (Kotlin): the last expression of the try or the catch that ran
t try-value "bad: 'y' is not an integer -1 42 0 fin 6 failed command hi [1, two] out in/0" <<'E'
val v = try { "x".toInt() } catch (e) { -1 }
fun parse(s) = try { s.toInt() } catch (e) { println("bad: " + e.message); 0 }
println(v, parse("42"), parse("y"))
val w = try {
  val a = 2
  a * 3
} catch (e: CommandFailure) {
  -2
} finally {
  println("fin")
}
println(w)
val k = try { run { false } } catch (e: CommandFailure) { "failed ${e.kind}" }
println(k, try { run { echo hi } } catch (e) { "no" })
println([1, 2].map { try { if (it == 2) throw "two" else it } catch (e) { e } })
val nested = try { try { throw "in" } catch (e) { throw "out " + e } } catch (e) { e }
println(nested)
E
t try-value-return "s:1:25: no return inside a try used as a value; write a statement try that assigns a var, or returns, in its bodies [D17]/2" <<'E'
fun f() { val x = try { return 1 } catch (e) { 2 }
return x }
E
t try-value-decl "s:1:1: a branch of a try used as a value ends in a declaration; its value would be null [D25]/2" <<'E'
val x = try { val y = 1 } catch (e) { 0 }
E
# exit passes try without catch, and runs finally; a thrown false is caught
t exit-runs-finally "fin/3" <<'E'
try { exit(3) } catch (e) { println("caught") } finally { println("fin") }
E
t throw-false "caught false/0" <<'E'
try { throw false } catch (e) { println("caught", e) }
E
t throw-null "true null done/0" <<'E'
try { throw null } catch (e: Any) { println("unexpected") } catch (e) { println(e == null, e) } finally { println("done") }
E

# try at the end of a lambda, finally-only try, else when, old value first in a[i] += …
t r8-f1 "log a/0" <<'E'
fun log(m) { println("log " + m) }
task("default") { try { log("a") } catch (e) { println("failed") } }
E
t r8-f2 "built/0" <<'E'
task("default") { try { run { echo built } } catch (e) { println("failed") } }
E
t r8-f3 "a 1/0" <<'E'
val f = { x -> when (x) { 1 -> try { "a" } catch (e) { "b" }; else -> "c" } }
println(f(1))
val g = { try { try { 1 } catch (e) { 2 } } catch (e) { 3 } }
println(g())
E
t r8-f4 "5 5 5/0" <<'E'
val a = try { 5 } finally { }
println(a)
val l = { try { 5 } finally { } }
println(l())
val b = if (true) try { 5 } finally { } else 0
println(b)
E
t r8-f5 "2 [2] P(n=2)/0" <<'E'
var y = 1
y += if (y > 0) { y = 50; 1 } else 0
println(y)
val a = [1]
a[0] += if (true) { a[0] = 100; 1 } else 0
println(a)
data class P(var n)
val p = P(1)
fun bump(): Int { p.n = 100; return 1 }
p.n += bump()
println(p)
E
t r8-f6 "one/0" <<'E'
val t = if (false) 0 else when (1) { 1 -> try { "one" } catch (e) { "?" }; else -> "x" }
println(t)
E
