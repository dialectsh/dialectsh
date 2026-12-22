# SPDX-License-Identifier: MIT

# Kotlin's list/map/string functions that real scripts reach for, let, repeat; hints for Kotlin names
t kotlin-batch "[1: [1, 3], 0: [2]] [a: 1, bb: 2] [1: a, 2: bb] 16 6 [1, 2, 3] [1, 10, 2, 20] [[1, a], [2, b]] true true"\
" [[2, 4], [1, 3]] [[1, 2], [3]] [3, 2, 1] [bb, cc, a] [1, 3] [1, 3] 0 until 2 [0, 1] 0 1 [a: 10, b: 20] a b.c a.b c abc 6"\
" xy 1 null [2, 4] [1, 3] 1x 2y  reduce of an empty list; use fold(start) { … } flatMap needs lists, not an integer/0" <<'E'
println([1, 2, 3].groupBy { it % 2 }, ["a", "bb"].associateWith { it.length }, ["a", "bb"].associateBy { it.length })
println([1, 2, 3].fold(10) { acc, x -> acc + x }, [1, 2, 3].reduce { a, b -> a * b })
println([[1, 2], [3]].flatten(), [1, 2].flatMap { [it, it * 10] }, [1, 2, 3].zip(["a", "b"]))
println([1, 2].none { it > 5 }, [].none(), [1, 2, 3, 4].partition { it % 2 == 0 }, [1, 2, 3].chunked(2))
println([3, 1, 2].sortedDescending(), ["bb", "a", "cc"].sortedByDescending { it.length }, [1, null, 3].mapNotNull { it }, [1, 2, 3].filterNot { it == 2 })
println([5, 6].indices, [5, 6].indices.toList())
val m = [a: 1, b: 2]
println(m.getOrElse("z") { 0 }, m.getOrElse("a") { 0 }, m.mapValues { k, v -> v * 10 })
println("a.b.c".substringBefore("."), "a.b.c".substringAfter("."), "a.b.c".substringBeforeLast("."), "a.b.c".substringAfterLast("."), "abc".substringBefore("x"))
println(5.let { it + 1 }, "x".let { it + "y" }, [1].let { it.size })
val s = null
println(s?.let { 1 })
val (evens, odds) = [1, 2, 3, 4].partition { it % 2 == 0 }
println(evens, odds)
for ((n, c) in [1, 2].zip(["x", "y"])) print("$n$c ")
println()
try { [].reduce { a, b -> a } } catch (e) { println(e.message) }
try { [1].flatMap { it } } catch (e) { println(e.message) }
E
t repeat "r0 r1 v repeat needs a count (an integer, 0 or more), not -1/0" <<'E'
repeat(2) { println("r$it") }
val r = repeat
r(1) { println("v") }
try { repeat(-1) { } } catch (e) { println(e.message) }
E
t hint-listof "s:1:9: unknown name 'listOf'; a list is written [1, 2] (or [] when empty), and can always be changed [D5]/2" <<'E'
println(listOf(1))
E
t hint-to "s:1:19: dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b] [D12]/2" <<'E'
val m = mapOf("a" to 1)
E

# D28: a lambda's last try with one body that gives a value and one that gives none; not for consumers that drop the value
t d28-mixed "s:2:1: this lambda ends in a try where the try gives a value and the catch gives none, so the lambda's value"\
" would be a quiet null when it fails; end the catch with a value (null if that is meant) [D28]/2" <<'E'
fun log(m) { println("log " + m) }
val r = ["1", "x"].map { try { it.toInt() } catch (e) { log(e.message) } }
println(r)
E
t d28-drops "log 'x' is not an integer log 'x' is not an integer [1, null] [1, -1] built/0" <<'E'
fun log(m) { println("log " + m) }
["1", "x"].forEach { try { it.toInt() } catch (e) { log(e.message) } }
task("default") { try { run { echo built } } catch (e) { println("failed") } }
val r = ["1", "x"].map { try { it.toInt() } catch (e) { log(e.message); null } }
println(r)
println(["1", "x"].map { try { it.toInt() } catch (e) { -1 } })
repeat(1) { try { 1 } catch (e) { println("x") } }
E
# a typed lambda parameter (Kotlin): the type ends at ->
t lambda-typed-param "C 2 z/0" <<'E'
val grade = { s: Int -> when (s) { in 0..79 -> "C"; else -> "A" } }
val f: (Int) -> Int = { x: Int -> x + 1 }
val g: (Int, String) -> String? = { a, b -> b }
println(grade(5), f(1), g(1, "z"))
E
# s.toRegex(): a pattern from a value (Kotlin); a bad one fails at the script's line
t to-regex "re: missing closing parenthesis (at 1) 1 true true 2/0" <<'E'
try { "(".toRegex() } catch (e) { println(e.message, e.line) }
println("a.c".toRegex().matches("abc"), re { x${"a.c".toRegex()}y }.matches("xabcy"), "E|W".toRegex().findAll("E x W").size)
E
# a lambda that ends in .start() gives the job (map); for forEach the job would be lost (E24)
t start-in-map "2/0" <<'E'
val jobs = (1..2).map { run { true }.start() }
jobs.forEach { it.wait() }
println(jobs.size)
E
# ?: throw / return / break / continue (Kotlin): throw anywhere, a jump where a val, a var or a statement takes the value
t elvis-jump "2 5 7 a 1 c 3 w 1 got 1 none s:14: boom/1" <<'E'
val m = [b: 2]
println(m.a ?: m.b ?: throw "x")
fun g() { val w = m.a ?: m.c ?: return 5
  return w }
fun h() { m.a ?: return 7
  return 8 }
println(g(), h())
for (k in ["a", "b", "c"]) { val v = [a: 1, c: 3][k] ?: continue
  println(k, v) }
var w = 0
for (k in ["a", "b", "c"]) { w = [a: 1][k] ?: break; println("w", w) }
fun f(x, k) { val v = x[k] ?: return "none"; return "got $v" }
println(f([a: 1], "a"), f([a: 1], "b"))
val z = null ?: throw "boom"
E
t elvis-jump-value "s:1:27: 'return' as a value only after ?: that gives a val, a var or a name its value: val x = a ?: return [D2]/2" <<'E'
fun f(m) = println(m.a ?: return 1)
E
# x = a ?: break keeps x; val x = a ?: return x sees the outer x; D28 only where the value is used
t elvis-jump-temps "2 missing k 5 1 10 5/0" <<'E'
val m = [a: "1", b: "2"]
var last = "none"
for (k in ["a", "b", "c", "d"]) { last = m.get(k) ?: break }
println(last)
fun f(x, m) { if (true) { val x = m.get(x) ?: return "missing " + x
    return "got " + x }
  return "" }
println(f("k", [:]))
fun g(m) { var n = 5; n = m.get("a") ?: return n; return n }
println(g([:]), g([a: 1]))
fun each(xs, f) { for (x in xs) f(x) }
each([1, 2]) { try { println(10 / it) } catch (e) { 0 } }
E
t d28-if-catch "s:1:1: this lambda ends in a try where the try gives a value and the catch gives none, so the lambda's value"\
" would be a quiet null when it fails; end the catch with a value (null if that is meant) [D28]/2" <<'E'
val r = ["1", "x"].map { try { it.toInt() } catch (e) { if (true) println("bad") } }
E
t r9-collections "true [0, 1, 0, 1, 2] [1, 2, 3] 7 none needs a function { … }/0" <<'E'
println([1, 2].none { it > 5 }, [1, 2].flatMap { 0..it }, [[1], 2..3].flatten())
println([a: null].getOrElse("a") { 7 })
try { println([1,2].none(5)) } catch (e) { println(e.message) }
E

# more Kotlin: entries, coerce*, string toList/first/last/ifEmpty, isNullOrEmpty on null, windowed, takeLast…; no sets (hint)
t kotlin-batch2 "[b] [[key: a, value: 1], [key: b, value: 2]] 3 0 4 1 [a, b, c] a c dflt b x true true false true [[1, 2,"\
" 3], [2, 3, 4], [3, 4, 5]] [[1, 2], [3, 4]] [2, 3] [1, 2] null [2, 3] [ab, b] 2.5 null 1 bbb null [0] [1] [a, b, c] a list"\
" has no method 'toSet'; dialectsh script has no sets: distinct() drops repeats, and a map's keys are a set 1 2/0" <<'E'
val m = [a: 1, b: 2]
println(m.entries.filter { it.value > 1 }.map { it.key }, m.entries)
println(5.coerceIn(0, 3), (-1).coerceAtLeast(0), 9.coerceAtMost(4), 2.5.coerceIn(0.0, 1.0))
println("abc".toList(), "abc".first(), "abc".last(), "".ifEmpty { "dflt" }, " ".ifBlank { "b" }, "x".ifEmpty { "y" })
val s: String? = null
println(s.isNullOrEmpty(), "".isNullOrBlank(), "a".isNullOrEmpty(), [].isNullOrEmpty())
println([1, 2, 3, 4, 5].windowed(3), [1, 2, 3, 4, 5].windowed(2, 2))
println([1, 2, 3].takeLast(2), [1, 2, 3].dropLast(1), [1, 2].getOrNull(5), [1, 2, 3].subList(1, 3))
println(["ab", "ac", "b"].distinctBy { it.first() }, [1, 2, 3, 4].average(), [].maxOrNull(), [3, 1].minOrNull())
println(["a", "bbb"].maxByOrNull { it.length }, [].minByOrNull { it }, [].ifEmpty { [0] }, [1].toMutableList())
println("a b  c".split(re { \s+ }))
val one = [1]
try { one.let { it }.toSet() } catch (e) { println(e.message) }
try { m.forEach { println(it.value) } } catch (e) { println(e.message) }
E
# strings: removePrefix/Suffix/Surrounding, trimStart/End, take/drop/takeLast/dropLast by characters
t string-trims "12 a x q a | hé lo lo h ab/0" <<'E'
println("v12".removePrefix("v"), "a.txt".removeSuffix(".txt"), "(x)".removeSurrounding("(", ")"), "\"q\"".removeSurrounding("\""), "  a ".trimStart() + "|", "héllo".take(2), "héllo".drop(3), "héllo".takeLast(2), "héllo".dropLast(4), "ab".take(9))
E
# Kotlin words dsh does not have: a message that names them, not "one statement per line"
t kt-modifier "s:1:1: dialectsh script has no 'private': write the declaration without it [D2]/2" <<'E'
private fun f() = 1
E
t kt-label "s:2:3: dialectsh script has no labels: break and continue act on the innermost loop; for an outer one move the"\
" loops into a function and return [D2]/2" <<'E'
for (i in 0..2) {
  loop@ while (true) { break }
}
E
t kt-run-scope "s:2:40: 'println(' is not a command: commands take no '('. dialectsh script goes outside run { } (which is not"\
" Kotlin's scope function: for x ?: run { … } write an if, or x ?: throw \"…\"); at the prompt, start it with ':' [E14]/2" <<'E'
val x = null
x?.let { println(it) } ?: run { println("none") }
E
t kt-generic-call "s:1:9: unknown name 'mutableMapOf'; a map is written [a: 1, \"b c\": 2] (or [:] when empty), and can always be changed [D5]/2" <<'E'
val m = mutableMapOf<String, Int>()
E
t kt-vararg "s:1:7: dialectsh script has no vararg: take a list, and call f([a, b]) [D2]/2" <<'E'
fun f(vararg xs) = xs.size
E
t kt-extension "s:1:5: dialectsh script has no extension functions: write fun name(s: String, …) and call name(x, …) [D2]/2" <<'E'
fun String.shout() = this.uppercase()
E
t kt-enum "s:1:1: dialectsh script has no enum classes: use strings, or a map from names to values [D2]/2" <<'E'
enum class Color { RED, GREEN }
E
t also "[1, 2] 2/0" <<'E'
val n = [1, 2].also { println(it) }.size
println(n)
E
# Groovy words: def, calls without parentheses, collect/findAll/…, <<, ..<, as, typed declarations
t gv-def "s:1:1: dialectsh script has no 'def': write val (var when it changes) [D2]/2" <<'E'
def x = 1
E
t gv-noparen "s:1:23: a call needs parentheses: println(…) [D12]/2" <<'E'
[1, 2].each { println it }
E
t gv-collect "s:2: a list has no method 'findAll'; dialectsh script says filter { }/1" <<'E'
val r = [1, 2]
println(r.findAll { it > 1 })
E
t gv-shift "s:2:3: dialectsh script has no '<<': l.add(x) appends to a list; there are no bit operators [D2]/2" <<'E'
val l = [1]
l << 2
E
t gv-as "s:1:13: dialectsh script has no 'as': x.toInt(), x.toDouble() or x.toString() convert, and 'is' tests [D2]/2" <<'E'
println("5" as Integer)
E
t gv-int "s:1:1: a declaration is val x: Int = … (or var) [D2]/2" <<'E'
int x = 1
E
t gv-strmul "s:1: '*' needs numbers, not a string; a repeated string is s.repeat(n)/1" <<'E'
println("ab" * 2)
E
# Kotlin's File, Math, System, StringBuilder, TODO: the dsh way
t kt-file "s:1: no-such-file: No such file or directory/1" <<'E'
println(File("no-such-file").readText())
E
# a task script's --help lists the tasks
t task-help "a  the a default/0" --help <<'E'
task("a", desc = "the a") { println("A") }
task("default", deps = ["a"]) { }
E
# a user's name from the hint tables compares with < as usual; coerce checks; string first/last with a predicate; partial windows
t r11-names "lt true/0" <<'E'
val check = 3
if (check<5) println("lt")
[1].forEach { error -> println(error<2) }
E
t r11-runtime "3 7 2 b b [[1, 2], [3, 4], [5]] coerceAtMost needs a number, not a string coerceIn needs two numbers, not null/0" <<'E'
println(5.coerceIn(1, 3), 5.coerceAtLeast(7), 5.coerceAtMost(2), "abc".first { it == "b" }, "abc".last { it != "c" }, [1,2,3,4,5].windowed(2, 2, true))
try { 5.coerceAtMost("x") } catch (e) { println(e.message) }
try { 5.coerceIn(1) } catch (e) { println(e.message) }
E
t r11-as "s:2:11: dialectsh script has no 'as': x.toInt(), x.toDouble() or x.toString() convert, and 'is' tests [D2]/2" <<'E'
val y = "5"
val x = y as String
E
t r11-e14-arg "s:2:14: unexpected '('; quote it [E14]/2" <<'E'
val x = 1
run { echo $x(1) }
E
t r11-map-each "s:2: a map has no method 'each'; dialectsh script says forEach { k, v -> }/1" <<'E'
val m = [a: 1]
m.each { k, v -> println(k) }
E
t r11-task-help "b  builds default/0" build --help <<'E'
task("b", desc = "builds") { println("building") }
task("default") { println("def") }
E
# .input on a jq result: jq takes its input as an argument
t jq-input-hint "s:1:23: a list has no method 'input'; .input(…) feeds commands: jq takes its input as jq(value) { … }, awk as"\
" awk(files) { … } or a command's .input [D22]/2" <<'E'
val names = jq { .a }.input("{}")
E

# Kotlin's add(i, x) inserts (it appended x's index and dropped x);
# remove/removeAll/retainAll/removeIf/slice/plus/minus; joinToString prefix/postfix; toSortedMap
t list-edit "[5, 1, 2, 9, 7] true [5, 1, 2, 9, 7] [5, 8, 1, 2, 9, 7] true false [5, 8, 1, 2, 9, 7] true [5, 1, 2] true [5,"\
" 1, 2] true [1, 3] [1, 2] [3, 1] [1, 2, 3] [2, 1] [2] [1, 2] <1>-<2> 1 [a: 1, b: 2] [1, 1] add: index 9 is out of range (0 to 3)/0" <<'E'
val l = [1, 2]
l.add(0, 5)
l.add(3, 9)
println(l, l.add(7), l)
l.addAll(1, [8, 8])
println(l, l.remove(8), l.remove(42), l)
println(l.removeAll { it > 7 }, l, l.retainAll([1, 2, 5]), l)
val r = [1, 2, 3, 4]
println(r.removeIf { it % 2 == 0 }, r, [1, 2, 3].slice(0..1), [1, 2, 3].slice([2, 0]))
println([1, 2].plus(3), [1, 2, 1].minus(1), [1, 2, 3].minus([1, 3]))
println([1, 2].joinToString(", ", "[", "]"), [1, 2].joinToString("-") { "<$it>" }, [1].joinToString())
println([b: 2, a: 1].toSortedMap())
val s = [1]
s.addAll(s)
println(s)
try { l.add(9, 1) } catch (e) { println(e.message) }
E
# a method given more arguments than it takes is an error, not a quiet drop (the numbers come from the runtime's definitions)
t method-arity "contains takes one argument, not 2 map takes one argument, not 2 get takes one argument, not 2 take takes"\
" one argument, not 2 repeat takes one argument, not 2/0" <<'E'
try { println("abc".contains("B", true)) } catch (e) { println(e.message) }
try { println([1, 2].map({ it }, 3)) } catch (e) { println(e.message) }
try { println([a: 1].get("a", 2)) } catch (e) { println(e.message) }
try { println((1..3).take(1, 2)) } catch (e) { println(e.message) }
try { "a".repeat(2, 3) } catch (e) { println(e.message) }
E
t collection-arity "add takes 2 arguments, not 3 addAll takes 2 arguments, not 3 copy takes one argument, not 2 [1] P(x=1, y=2)/0" <<'E'
data class P(val x, val y)
val l = [1]
try { l.add(0, 2, 3) } catch (e) { println(e.message) }
try { l.addAll(0, [2], [3]) } catch (e) { println(e.message) }
try { P(0, 0).copy([x: 1], [y: 2]) } catch (e) { println(e.message) }
println(l, P(0, 0).copy(x = 1, y = 2))
E
t prelude-arity "s:1:19: pow takes 2 arguments, not 3 [D8]/2" <<'E'
println(pow(2, 3, 4))
E
t cond-list-cmp "-1 1 0 s:2: a condition needs a Boolean, not a list; test it: x.isEmpty()/1" <<'E'
println("a".compareTo("b"), "b".compareTo("a"), "a".compareTo("a"))
if ([]) println(1)
E
# a command block's methods with too many arguments: E22 when compiled
t chain-arity "s:1:20: '.input()' takes one argument, not 2 [E22]/2" <<'E'
println(run { cat }.input("a", "b").text())
E
t object-arity "matches takes one argument, not 2 wait takes no arguments, not 1/0" <<'E'
try { println(re { a }.matches("a", 2)) } catch (e) { println(e.message) }
val j = run { sleep 0 }.start()
try { j.wait(1) } catch (e) { println(e.message) }
j.wait()
E

# a first-time user's surprises: Match record, assert { msg }, strict toInt, toJson args, regex
# replace/contains/matches on strings, roundToInt, getOrPut, associate, list sort keys
t newuser "12-34 [12-34, 12, 34] 5 Match(value=12-34, start=5, end=10, groups=[12-34, 12, 34]) Match has no property"\
" 'groupValues'; a match has value, start, end and groups (groups[0] the whole match, groups[1] the first group) assertion"\
" failed: expected 5 42 42 +7 7  42  null 0x1F null 1e3 null 3.0 null 1000.0 1.5 null ' 42 ' is not an integer; trim() it"\
" first '3.0' is not an integer; toDouble().toInt() takes a decimal toJson takes no arguments, not 1; for indented JSON:"\
" x.toJson(indent = 2) 1a 2b true true 3 -2 7 true 1 1 [k: 1] [a: 1, bb: 2] [z, x, y]/0" <<'E'
val m = re { (\d+)-(\d+) }.find("call 12-34")!!
println(m.value, m.groups, m["start"], m)
try { println(m.groupValues) } catch (e) { println(e.message) }
assert("5" == "5") { "never" }
try { assert("6" == "5") { "expected 5" } } catch (e) { println(e.message) }
for (s in ["42", "+7", " 42 ", "0x1F", "1e3", "3.0"]) println(s, s.toIntOrNull())
println("1e3".toDouble(), " 1.5 ".toDouble(), "0x1F".toDoubleOrNull())
try { " 42 ".toInt() } catch (e) { println(e.message) }
try { "3.0".toInt() } catch (e) { println(e.message) }
try { [1].toJson(2) } catch (e) { println(e.message) }
println("a=1 b=2".replace(re { (\w)=(\d) }) { it.groups[2] + it.groups[1] }, "abc".contains(re { b. }), "abc".matches(re { a.c }))
println(2.5.roundToInt(), (-2.5).roundToInt(), 7.toLong(), "x ".isNotBlank())
val cache = [:]
println(cache.getOrPut("k") { 1 }, cache.getOrPut("k") { 2 }, cache)
println(["a", "bb"].associate { [it, it.length] })
data class P(val dept, val name)
println([P("b", "y"), P("a", "z"), P("b", "x")].sortedBy { [it.dept, it.name] }.map { it.name })
E
# a dsh task's deps only order it: a dependency without outputs does not force a rebuild
mkdir -p tk/out; printf 'x\n' > tk/a.in; touch -t 202001010000 tk/a.in; printf 'x\n' > tk/out/a
t task-dep-noforce "obj: up to date/0" <<'E'
task("dirs") { run { mkdir -p tk/out } }
task("obj", deps = ["dirs"], inputs = ["tk/a.in"], outputs = ["tk/out/a"]) { run { cp tk/a.in tk/out/a }; println("made") }
task("default", deps = ["obj"]) { }
E
# a shell user's surprises: "".lines() is []; split with a limit; eprintln to stderr; .timeout with .start() names the way
t shell-user "[] 0 [a] 0 [a, b c d] [a, b   c] [a, b] to stderr 1 out/0" <<'E'
println("".lines(), "".lines().size, "a\n".lines(), run { true }.lines().size)
println("a b c d".split(" ", 2), "a  b   c".split(re { \s+ }, 2), "a,b".split(",", 0))
eprintln("to stderr", 1)
println("out")
try { val j = run { sleep 1 }.timeout(3).start() } catch (e) { println(e.message) }
E
# Python habits: each names the dsh way
t py-len "s:1:9: unknown name 'len'; write xs.size for a list or map, s.length for a string [D5]/2" <<'E'
println(len([1, 2]))
E
t py-slice "s:2:12: a part of a list is xs.subList(a, b) or xs.slice(a until b); of a string, s.substring(a, b) [D2]/2" <<'E'
val l = [1, 2, 3]
println(l[1:2])
E
t py-and "s:1:14: write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators [D2]/2" <<'E'
println(true and false)
E
t py-comprehension "s:1:16: a list from a list is xs.map { … } (or filter { … }); for is a statement [D2]/2" <<'E'
println([x * 2 for x in [1, 2]])
E
t py-append "s:2: a list has no method 'append'; dialectsh script says add(x)/1" <<'E'
val l = [1]
l.append(2)
E
# a data analyst's surprises: format pads by characters; %d with a fraction; pow overflow names pow; IN with a list; return in a value if
t analyst "Zoë   |    é|ëé| Zoë   |   2.3|3   | format: value 1 (2.5) is not a whole number, and %d needs one ('/' is exact"\
" in dialectsh script): for integer division write a.floorDiv(b), or round: x.roundToInt(), or %.0f pow(10, 19) is too large"\
" to keep exactly; for an approximate value: pow(10.toDouble(), 19) 1024 1.4142135623730951 [[id: 1]] [[id: 1]]/0" <<'E'
println("%-6s|%5s|%.2s|".format("Zoë", "é", "ëéx"), "Zoë".padEnd(6) + "|", "%5.1f|%-4d|".format(2.25, 3))
try { println("%d".format(2.5)) } catch (e) { println(e.message) }
try { println(pow(10, 19)) } catch (e) { println(e.message) }
println(pow(2, 10), pow(2.toDouble(), 0.5))
val ids = [1, 2]
sql { create table t(id int) }
sql { insert into t values (1) }
println(sql { select id from t where id in ($ids) })
println(sql { select id from t where id in (select value from json_each(${ids.toJson()})) })
E
t analyst-return "1 none/0" <<'E'
fun f(a) { val p = (if (a != null) 1 else null) ?: return "none"
return p }
println(f(1), f(null))
E
# onExit: last registered first, also from a function; e.status and e.signal; a failing block is told after
# the script's own failure, and the next one runs; exit() and onExit inside onExit are refused
t onexit "true from a function second cleaned 0 null/0" <<'E'
val tmp = run { mktemp -d }
onExit { e -> run { rm -rf $tmp }; println("cleaned", e.status, e.signal) }
onExit { println("second") }
fun helper() { onExit { println("from a function") } }
helper()
println(run { test -d $tmp }.ok())
E
t onexit-fail "s:4: false: exit status 1 onExit: s:3: exit() inside onExit: the script is already ending, with its own"\
" status onExit: s:2: division by zero status 1/1" <<'E'
onExit { e -> println("status", e.status) }
onExit { println(1 / 0) }
onExit { exit(0) }
run { false }
E
t onexit-exit "onExit: s:2: Exit has no property 'sig' status 3/3" <<'E'
onExit { e -> println("status", e.status) }
onExit { e -> println(e.sig) }
exit(3)
E
# a signal runs the blocks (the script signals itself); a second signal skips the rest; the status stays the signal's
t onexit-signal "start cleanup 143 SIGTERM/143" <<'E'
onExit { println("skipped by the second signal") }
onExit { e -> println("cleanup", e.status, e.signal); run { /bin/sh -c 'kill -TERM $PPID' }; while (true) { } }
println("start")
run { /bin/sh -c 'kill -TERM $PPID; sleep 5' }
println("not reached")
E
t onexit-task "s:1: onExit inside a task: register it in the script's body, before the tasks run/1" a <<'E'
task("a") { onExit { } }
E
# the built-in tar honours -f and -C (toys.stacktop was unset in applet threads) and -z ends (gzip no longer holds its own input's write end)
t tar-f "sub/ sub/f d/sub/f/0" <<'E'
run { rm -rf tt; mkdir -p tt/d/sub }
run { cp /etc/hostname tt/d/sub/f }
run { tar -czf tt/a.tgz -C tt/d sub }
println(run { tar -tzf tt/a.tgz }.lines().joinToString(" "))
run { tar -cf tt/b.tar -C tt d }
run { mkdir -p tt/x }
run { tar -xf tt/b.tar -C tt/x }
println(run { find tt/x/d -type f }.lines().map { it.removePrefix("tt/x/") }.joinToString(" "))
run { rm -rf tt }
E
# re { $p } is the end anchor then 'p', which never matches: refused, naming toRegex()
t re-dollar-name "s:2:34: '\$p' in re { } is the end anchor, then 'p'; a pattern held in a value is p.toRegex(), and \${p} puts"\
" its text in as plain characters [R2]/2" <<'E'
val p = ".*\\.md"
println("README.md".matches(re { $p }))
E
# Groovy habits: ternary, new, catch (Type e), name: value, sum { }, keySet, String.format, *., <=>, annotations
t groovy-ternary "s:2:15: dialectsh script has no ?: ternary: write if (c) a else b [D2]/2" <<'E'
val x = 3
val y = x > 2 ? "big" : "small"
E
t groovy-new "s:1:13: dialectsh script has no 'new': a data class is called as P(…); a file is read with run { cat f }, JSON with s.parseJson() [D2]/2" <<'E'
val d = new File("x")
E
t groovy-catch "s:1:16: a catch is written catch (e: Exception), or catch (e) for any [D2]/2" <<'E'
try { } catch (Exception e) { }
E
t groovy-named "s:1:15: a named argument is written name = value [D2]/2" <<'E'
task("x", desc: "y") { }
E
t groovy-sum-block "s:1: sum takes no arguments, not 1; with a block it is sumOf { … }/1" <<'E'
println([1, 2].sum { it })
E
t groovy-spread "s:2:10: dialectsh script has no spread '*.': write xs.map { it.name } [D2]/2" <<'E'
val l = [1]
println(l*.toString())
E

# exact numbers at the integer-only places and the boundaries (spec/10-dsh.md "Numbers")
t exact-bounds "take needs a count (an integer, 0 or more), not 0.5; '/' is exact: for integer division write a div b"\
" (a.floorDiv(b) rounds down), or round: x.roundToInt() an index is an integer, not a rational (0.5); '/' is exact: for"\
" integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() a range needs two integers, not a"\
" rational; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() '%' takes"\
" integers (it is Kotlin's rem), not 0.5; '/' is exact in dialectsh script: if that came from a division, write"\
" a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b) step needs a positive integer, not 0.5; '/' is"\
" exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() find: the start is a"\
" character index 7 0.33 0.33 1.5 5/6 sql: the fraction 1/3 has no decimal form, so it cannot be a parameter (SQLite has"\
" integers and REAL); write x.decimal(n), x.toDouble(), or x.toString() for TEXT true [[x: 9223372036854775807, y:"\
" 4611686018427387904, z: -9223372036854775808, w: -4611686018427387905]] [[x: 9223372036854775806, y: -9223372036854775808]]/0" <<'E'
val h = 1 / 2
try { "abc".take(h) } catch (e) { println(e.message) }
try { [1, 2][h] } catch (e) { println(e.message) }
try { for (i in 0 until h) {} } catch (e) { println(e.message) }
try { 7 % h } catch (e) { println(e.message) }
try { (1..10 step h).toList() } catch (e) { println(e.message) }
try { re { a }.find("a", h) } catch (e) { println(e.message) }
println("3.50".toRational() * 2, "%.2f".format(1 / 3), (1 / 3).decimal(2), [1, 2].average(), [1 / 2, 1 / 3].sum().toString())
val db = sqlite.open(":memory:")
try { sql(db) { select ${1 / 3} } } catch (e) { println(e.message) }
println(sql(db) { select ${h.toDouble()} as x }[0].x is Rational)
println(sql(db) { select 9223372036854775807 as x, 4611686018427387904 as y, -9223372036854775808 as z, -4611686018427387905 as w })
println(sql(db) { select ${9223372036854775807} - 1 as x, ${-9223372036854775807 - 1} as y })
E
t exact-ops "3.5 -3 -4 2 0.5 1/3 0.25 1 true false [-0.5, 1/3, 0.5, 1] 3 -3 3 -2 2.68 -2.68 0.1 1e-3 0.001 false true 0.3 [0.1, 0.2] 0.3/0" <<'E'
println(7 / 2, (-7 / 2).toInt(), (-7).floorDiv(2), (-7).mod(3), (7 / 2).mod(1), (1 / 3).toString(), 0.25, 3 * (1 / 3))
println(1 / 3 < 0.5, 1 / 3 == 0.33, [1, 0.5, -1 / 2, 1 / 3].sorted())
println((5 / 2).roundToInt(), (-7 / 2).toInt(), 2.5.roundToInt(), (-5 / 2).roundToInt(), 2.675.decimal(2), (-2.675).decimal(2))
println(1e-1, "1e-3".toRational().toString().replace("0.001", "1e-3"), "1/1000".toRational(), 0.1 == 0.1.toDouble(), 0.5 == 0.5.toDouble())
val j = "[0.1, 0.2]".parseJson()
println(0.1 + 0.2, j, j[0] + j[1])
E
