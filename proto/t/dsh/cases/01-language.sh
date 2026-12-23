# SPDX-License-Identifier: MIT

# values and operators
t values "1 2.5 true null x [1, 2] [a: 1, b c: 2] [:]/0" <<'E'
println(1, 2.5, true, null, "x", [1, 2], [a: 1, "b c": 2], [:])
E
t arith "3.5 3.5 -3.5 3 -1 7 x1 [1, 2, 3]/0" <<'E'
println(7 / 2, 7.0 / 2, -7 / 2, 7.floorDiv(2), -7 % 2, 3 + 4, "x" + 1, [1, 2] + 3)
E
t plus-string-left "s:1: '+' cannot join an integer and a string; to join in this order write x.toString() + s or \"\$x\$s\"/1" <<'E'
println(1 + "x")
E
# a number + text that reads as a number: the advice keeps the order (s + x would be the text rule's error) and names
# the sum; each rewrite works when pasted
t plus-string-left-num "s:4: '+' cannot join an integer and a string; to join in this order write x.toString() + s or"\
" \"\$x\$s\"; for the sum, if it fits, write x + s.toInt() 510 510 15 s:6: '+' cannot join a rational and a string; to join"\
" in this order write x.toString() + s; for the sum, if it fits, write x + s.trim().toInt() 1/3 10  31/3/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
var x = 5
var s = "10"
t { println(x + s) }
println(x.toString() + s, "$x$s", x + s.toInt())
t { val x = 1 / 3; val s = " 10 "; println(x + s) }
val q = 1 / 3
val w = " 10 "
println(q.toString() + w, (q + w.trim().toInt()).toString())
E
t divzero "s:1: division by zero/1" <<'E'
println(1 / 0)
E
t strict-plus "s:2: '-' needs numbers, not a string/1" <<'E'
val s = "10"
println(s - 1)
E
# a \u surrogate pair is one character, half of one is refused (strings and sel queries)
t u-surrogate-pair "😀|é 3 7 1/0" <<'E'
val s = "😀|é"
println(s, s.length, run { printf %s ${s} | wc -c }.trim())
println(sel { ."😀" }.get([("😀"): 1]))
E
t u-surrogate-lone "s:1:11: \\uD800 is half of a UTF-16 surrogate pair, not a character; write the pair (\\uD83D\\uDE00) or the character itself [D7]/2" <<'E'
println("a\uD800b")
E
t u-surrogate-lone-low "s:1:10: \\uDE00 is half of a UTF-16 surrogate pair, not a character; write the pair (\\uD83D\\uDE00) or the character itself [D7]/2" <<'E'
println("\uDE00\uD83D")
E
t u-surrogate-sel "s:1:17: sel: \\uD83D is half of a UTF-16 surrogate pair, not a character [D1]/2" <<'E'
println(sel { ."\uD83D" })
E
# x++ takes the literal path of x += 1 (same results); the generic-function hint is current
t incdec-literal "integer overflow: the result of '+' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807);"\
" for an approximate value convert first: x.toDouble() 1 2.5 [a: 2] true/0" <<'E'
var i = 0
i++
i++
i--
var j = 9223372036854775807
try { j++ } catch (e) { println(e.message) }
var d = 1.5
d++
val m = [a: 1]
m.a++
var n = -4611686018427387903
n--
n++
println(i, d, m, n < 0)
E
t run-trap "s:1:7: 'trap' is not a command here; use onExit { } for the end of the script, or try { } finally { } around the code [E19]/2" <<'E'
run { trap "echo x" EXIT }
E
t generic-fun "s:1:5: dialectsh script has no generic functions: write fun name(x) without <T>: a parameter without a type"\
" takes any value, and one with a type (x: Number) is checked [D2]/2" <<'E'
fun <T> g(x: T) = x
E
# count on a map gives a one-parameter lambda the entry, as filter does
t map-count-it "[b: 2] 1 1 2 1/0" <<'E'
val m = [a: 1, b: 2]
println(m.filter { it.value > 1 }, m.count { it.value > 1 }, m.count { k, v -> v > 1 }, m.count(), "{\"x\": 1}".parseJson().count { it.key == "x" })
E
t compare "true false true/0" <<'E'
println(1 < 2, "b" < "a", [1, [2]] == [1, [2]])
E
t compare-mixed "s:1: '<' compares two numbers or two strings, not an integer and a string/1" <<'E'
println(1 < "2")
E
t bool-strict "s:2: a condition needs a Boolean, not an integer; compare it: x != 0/1" <<'E'
val n = 1
if (n) println("yes")
E
t null-is-no "s:2: a condition needs a Boolean, not null; write x == true, x ?: false, or x != null/1" <<'E'
val x = null
if (x) println("yes") else println("no")
E
t null-cond-ops "n n true s:6: a condition needs a Boolean, not null; write x == true, x ?: false, or x != null/1" <<'E'
val m = [a: true]
if (m.b ?: false) println("y") else println("n")
if (m.b == true) println("y") else println("n")
val x = null
println(x != null && x.ok || m.a)
println(!m.verbos)
E
t index0 "a c 3 s:3: index 3 is out of range (size 3)/1" <<'E'
val l = ["a", "b", "c"]
println(l[0], l[l.size - 1], l.size)
println(l[3])
E
t negative-index-hint "s:1: index -1 is out of range (size 1); use xs.last() for the last element or xs[xs.size - n] to count from the end/1" <<'E'
println([1][-1])
E
t negative-index-count "s:2: index -2 is out of range (size 3); use xs.last() for the last element or xs[xs.size - n] to count from the end/1" <<'E'
val xs = [1, 2, 3]
println(xs[-2])
E
t negative-string-index "s:1: index -1 is out of range (length 1); use xs.last() for the last element or xs[xs.length - n] to count from the end/1" <<'E'
println("é"[-1])
E
t yaml-surrogate-pair "😀 😀 𐀀 􏿿 😀/0" <<'E'
println("\"\\uD83D\\uDE00\"".parseYaml())
println("[\"\\uD83D\\uDE00\", \"\\uD800\\uDC00\", \"\\uDBFF\\uDFFF\"]".parseYaml().joinToString(" "))
println("\"\\U0001F600\"".parseYaml())
E
t yaml-surrogate-lone "bad bad bad bad/0" <<'E'
for (text in ["\"\\uD800\"", "[\"\\uDC00\"]", "\"\\U0000D800\"", "\"a\n  \\uD800\""]) {
  try { text.parseYaml(); println("accepted") } catch (e: ParseFailure) { println("bad") }
}
E
t map-ops "1 null 2 [a: 1, b: 2, c: 9] true/0" <<'E'
val m = [a: 1, b: 2]
println(m.a, m.z, m["b"])
m.c = 9
println(m, "a" in m)
E
t map-keys "[x: 1, 2: two, y z: 3]/0" <<'E'
val k = "x"
println([(k): 1, 2: "two", "y z": 3])
E
t elvis-safe "none 3 5/0" <<'E'
val a = null
val b = [1, 2, 3]
println(a?.size ?: "none", b?.size, a ?: 5)
E
t notnull "s:2: null where a value is needed (!!)/1" <<'E'
val a = null
println(a!!)
E
t ranges "0123 01234 true false/0" <<'E'
for (i in 0 until 4) print(i)
print(" ")
for (i in 0..4) print(i)
println(" " + (3 in 0..3), 3 in 0 until 3)
E
t strings "hi world 5 [a, b, c] HELLO true bc/0" <<'E'
val w = "world"
println("hi $w ${w.length}", "a,b,c".split(","), "hello".uppercase(), "abc".startsWith("a"), "abc".substring(1, 3))
E
t raw-string "<a   b 2>/0" <<'E'
val n = 2
val s = """
    a
      b $n
    """
println("<" + s + ">")
E
t single-quote 'a $x b/0' <<'E'
println('a $x b')
E
t escapes 'a b "q" $/0' <<'E'
println("a\tb \"q\" \$")
E

# declarations, functions, lambdas
t val-assign "s:2:1: 'x' is a val; only a var can be assigned: declare it var x to change it [D4]/2" <<'E'
val x = 1
x = 2
E
t unknown "s:2:9: unknown name 'y' [D5]/2" <<'E'
val x = 1
println(y)
E
t reserved "s:1:5: names starting with '__' are reserved [D3]/2" <<'E'
val __d = 1
E
t block-name "s:1:5: 'run' is a block language and cannot be a name [D3]/2" <<'E'
val run = 1
E
t fun "120 6 hi/0" <<'E'
fun fact(n) { if (n <= 1) return 1; return n * fact(n - 1) }
fun add(a, b = 1) = a + b
fun greet(): String { return "hi" }
println(fact(5), add(5), greet())
E
t hoist-order "7/0" <<'E'
fun a() = b() + 1
fun b() = 6
println(a())
E
t lambdas "[2, 4] 3 [3] 1-2/0" <<'E'
val xs = [1, 2]
val f = { x, y -> x + y }
println(xs.map { it * 2 }, f(1, 2), [1, 2, 3].filter { it > 2 }, xs.joinToString("-"))
E
t trailing "a1 b2/0" <<'E'
fun each(l, f) { for (x in l) f(x) }
var out = ""
each([1, 2]) { out += (if (it == 1) "a" else " b") + it }
println(out)
E
t return-lambda "s:1:11: no return in a lambda; its last expression is its value [D17]/2" <<'E'
val f = { return 1 }
E
t ifexpr "big small/0" <<'E'
fun size(n) = if (n > 10) "big" else "small"
println(size(11), size(1))
E
t loops "1 3 5 | a=1 b=2 | 0:x 1:y/0" <<'E'
var i = 0
while (true) { i++; if (i > 5) break; if (i % 2 == 0) continue; print("$i ") }
print("| ")
for ((k, v) in [a: 1, b: 2]) print("$k=$v ")
print("| ")
for ((n, s) in ["x", "y"].withIndex()) print("$n:$s ")
println()
E
t destructure "1 2/0" <<'E'
val (a, b) = [1, 2]
println(a, b)
E
t break-outside "s:1:1: 'break' outside a loop [D16]/2" <<'E'
break
E
t try-catch "caught: boom fin 3/0" <<'E'
try { throw "boom" } catch (e) { println("caught: " + e.message) } finally { println("fin") }
try { throw [code: 3] } catch (e) { println(e.code) }
E
t throw-uncaught "s:2: [code: 1]/1" <<'E'
val x = 1
throw [code: x]
E
t types "3/0" <<'E'
val x: Int = 1
fun f(a: Int, b: List<String>?): Int = a + b!!.size
println(f(x, ["a", "b"]))
E
t comments "1 2/0" <<'E'
// line
val a = 1 /* inline /* nested */ */
println(a, 2) // end
E
t semicolons "1 2/0" <<'E'
val a = 1; val b = 2; println(a, b)
E
t one-per-line "s:1:11: one statement per line; put ';' between statements [D12]/2" <<'E'
val a = 1 val b = 2
E
t continuation "6 true/0" <<'E'
val s = 1 +
  2 +
  3
val b = true
  && s == 6
println(s, b)
E
t keyword-names "1/0" <<'E'
val end = 1
println(end)
E

t when "zero small mid ten-ish other odd 1 odd 3 five B/0" <<'E'
fun kind(x) = when (x) {
  0 -> "zero"
  1, 2 -> "small"
  in 3..9 -> "mid"
  !in [10, 11] -> "other"
  else -> "ten-ish"
}
println(kind(0), kind(2), kind(5), kind(10), kind(50))
for (i in 0 until 6) {
  when {
    i % 2 == 0 -> continue
    i == 5 -> { println("five"); break }
    else -> print("odd $i ")
  }
}
val s = "b"
when (s) { "a" -> println("A"); "b" -> println("B") }
E
t when-else "s:1:9: a when used as a value needs an else [D13]/2" <<'E'
val v = when (1) {
  1 -> 2
}
E
t when-line "s:4: index 5 is out of range (size 1)/1" <<'E'
val l = [1]
when (l.size) {
  0 -> println("none")
  1 -> println(l[5])
}
E

t named-args "box:1x2 x:1x2 box:3x5 -1 12 task ran/0" <<'E'
fun box(w, h = 2, label = "box") = "$label:${w}x$h"
println(box(1), box(1, label = "x"), box(h = 5, w = 3))
fun late(a, b) = a - b
println(late(b = 2, a = 1))
fun each(xs, f) { for (x in xs) f(x) }
each(xs = [1, 2]) { print(it) }
println()
task("default", desc = "named", deps = []) { println("task ran") }
E
t named-unknown "s:2:3: no parameter 'b' [D8]/2" <<'E'
fun f(a) = a
f(b = 1)
E
t named-method "s:1:18: a string's trim takes no options (no name = value) [D8]/2" <<'E'
println("x".trim(a = 1))
E
t early-call "s:1: 'f' is called before line 2 has run: it uses 'x', which gets its value there/1" <<'E'
println(f())
val x = 1
fun f() = x
E

t data-class "Point(x=1, y=2) Point(x=1, y=0) 1 true false Point(x=1, y=5) 0 [Point(x=1, y=1), Point(x=3, y=0)]/0" <<'E'
data class Point(val x: Int, val y: Int = 0)
val p = Point(1, 2)
val q = Point(x = 1)
println(p, q, p.x, p == Point(1, 2), p == [x: 1, y: 2], p.copy(y = 5), q.y, [Point(3), Point(1, 1)].sortedBy { it.x })
E
t data-copy "s:2: Point has no property 'z'/1" <<'E'
data class Point(val x)
Point(1).copy(z = 1)
E

t safe-call-lazy "null a 2/0" <<'E'
val x = null
println(x?.f(println("ran")))
val s = "ab"
println(s?.substring(0, 1), s?.length)
E
