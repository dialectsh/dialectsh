#!/bin/sh
# SPDX-License-Identifier: MIT
# dsh tests: t/dsh/run.sh [dsh]. Every line must say ok. Language: spec/10-dsh.md
H=$(realpath "$(dirname "$0")/../.."); D=${1:-$H/build/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; T=$(mktemp -d); bad=0
cd "$T" || exit 1
# t NAME WANT: the script comes on stdin; WANT is output (both streams, file name cut, lines joined by spaces)/status.
# Call traces (spec/10 "Call traces") are left out (DSH_NOTRACE); tt NAME WANT keeps them
# (dsh runs in a subshell whose own stderr is /dev/null: dash reports a child killed by a signal, "Terminated", on
# its stderr, which would otherwise be the captured stream)
NT=1
tt() { NT=; t "$@"; NT=1; }
t() { tn=$1 tw=$2; shift 2; cat > s.dsh; got=$( { (DSH_NOTRACE=$NT; export DSH_NOTRACE; exec timeout 15 "$D" s.dsh "$@" </dev/null 2>&1); echo "/$?"; } 2>/dev/null); got=$(printf %s "$got" | sed "s,[^ ]*s\.dsh:,s:,g" | tr '\n\t' '  ' | sed 's, */\([0-9]*\) *$,/\1,')
  want=$(printf %s "$tw"); if [ "$got" = "$want" ]; then echo "ok $tn"; else echo "BAD $tn: want '$want' got '$got'"; bad=1; fi; }
# zt ZONE NAME WANT [ARGS]: t in the named zone, skipped where the system has no zone database for it (a C library falls
# back to UTC: Alpine and slim images come without tzdata)
zt() { tz=$1; shift; if [ -f "/usr/share/zoneinfo/$tz" ]; then TZ=$tz t "$@"; else cat > /dev/null; echo "skip $1 (no /usr/share/zoneinfo/$tz: install tzdata)"; fi; }
# ck NAME WANT [OPTIONS]: dialectsh --check on the script from stdin; WANT as for t (the report is on stdout)
ck() { tn=$1 tw=$2; shift 2; cat > s.dsh; got=$(timeout 15 "$D" "$@" --check s.dsh </dev/null 2>&1; echo "/$?"); got=$(printf %s "$got" | sed "s,[^ ]*s\.dsh:,s:,g" | tr '\n\t' '  ' | sed 's, */\([0-9]*\) *$,/\1,')
  want=$(printf %s "$tw"); if [ "$got" = "$want" ]; then echo "ok $tn"; else echo "BAD $tn: want '$want' got '$got'"; bad=1; fi; }
# lines: the generated Lua never has more lines than the source (and the compiler succeeded with some)
lines() { cat > s.dsh; n=$(wc -l < s.dsh); timeout 15 "$D" --dialect dsh --dump "$(cat s.dsh)" </dev/null > s.lua; st=$?; m=$(wc -l < s.lua); if [ $st = 0 ] && [ -s s.lua ] && [ "$m" -le $((n + 1)) ]; then echo "ok lines $1"; else echo "BAD lines $1: $n source, $m generated"; bad=1; fi; }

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
t plus-string-left-num "s:4: '+' cannot join an integer and a string; to join in this order write x.toString() + s or \"\$x\$s\"; for the sum, if it fits, write x + s.toInt() 510 510 15 s:6: '+' cannot join a rational and a string; to join in this order write x.toString() + s; for the sum, if it fits, write x + s.trim().toInt() 1/3 10  31/3/0" <<'E'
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
t u-surrogate-lone "s:1: \\uD800 is half of a UTF-16 surrogate pair, not a character; write the pair (\\uD83D\\uDE00) or the character itself [D7]/2" <<'E'
println("a\uD800b")
E
t u-surrogate-lone-low "s:1: \\uDE00 is half of a UTF-16 surrogate pair, not a character; write the pair (\\uD83D\\uDE00) or the character itself [D7]/2" <<'E'
println("\uDE00\uD83D")
E
t u-surrogate-sel "s:1: sel: \\uD83D is half of a UTF-16 surrogate pair, not a character [D1]/2" <<'E'
println(sel { ."\uD83D" })
E
# x++ takes the literal path of x += 1 (same results); the generic-function hint is current
t incdec-literal "integer overflow: the result of '+' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble() 1 2.5 [a: 2] true/0" <<'E'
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
t run-trap "s:1: 'trap' is not a command here; use onExit { } for the end of the script, or try { } finally { } around the code [E19]/2" <<'E'
run { trap "echo x" EXIT }
E
t generic-fun "s:1: dialectsh script has no generic functions: write fun name(x) without <T>: a parameter without a type takes any value, and one with a type (x: Number) is checked [D2]/2" <<'E'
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
t val-assign "s:2: 'x' is a val; only a var can be assigned [D4]/2" <<'E'
val x = 1
x = 2
E
t unknown "s:2: unknown name 'y' [D5]/2" <<'E'
val x = 1
println(y)
E
t reserved "s:1: names starting with '__' are reserved [D3]/2" <<'E'
val __d = 1
E
t block-name "s:1: 'run' is a block language and cannot be a name [D3]/2" <<'E'
val run = 1
E
t fun "120 6 hi/0" <<'E'
fun fact(n) { if (n <= 1) return 1; return n * fact(n - 1) }
fun add(a, b = 1) = a + b
fun greet(): String { return "hi" }
println(fact(5), add(5), greet())
E
t hoist "7/0" <<'E'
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
t return-lambda "s:1: no return in a lambda; its last expression is its value [D17]/2" <<'E'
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
t break-outside "s:1: 'break' outside a loop [D16]/2" <<'E'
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
t one-per-line "s:1: one statement per line; put ';' between statements [D12]/2" <<'E'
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
t when-else "s:3: a when used as a value needs an else [D13]/2" <<'E'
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
t named-unknown "s:2: no parameter 'b' [D8]/2" <<'E'
fun f(a) = a
f(b = 1)
E
t named-method "s:1: a string's trim takes no options (no name = value) [D8]/2" <<'E'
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

# run { }: commands
t run-text "[hi there]/0" <<'E'
val r = run { echo   hi   there }
println("[$r]")
E
t run-stmt "a b/0" <<'E'
run {
  echo a
  echo b
}
E
t run-fail "s:1: false: exit status 1/1" <<'E'
run { false }
E
t run-values "x y|z one-arg/0" <<'E'
val xs = ["x", "y|z"]
val s = "one-arg"
run { echo $xs }
run { printf '%s\n' "$s" }
E
t run-list-one-per-arg "3/0" <<'E'
val files = ["a b", "c", "d"]
println(run { printf '%s\n' $files | wc -l }.trim())
E
t run-ok "yes no/0" <<'E'
if (run { true }.ok()) print("yes ")
if (!run { grep -q x /dev/null }.ok()) println("no")
E
# grep -o, grep -w and sed s///N search on along a line from an offset (REG_STARTEND; where the C library has none, as
# musl, core/vp.c's vp_regexec: without it grep -o looped for good)
t grep-sed-along "ab ab ab foo foo 1 a.X.a baa/0" <<'E'
println(run { printf 'ab ab ab\n--\n' | grep -o 'a.' }.text())
println(run { printf 'foo\n--\nfoofoo foo\n' | grep -ow foo }.text())
println(run { printf 'foo\n--\n' | grep -c '\w' }.text())
println(run { printf 'a.a.a\n' | sed 's/a/X/2' }.text())
println(run { printf 'aaa\n' | sed 's/^a/b/g' }.text())
E
# one regex engine on every C library (third_party/freebsd-regex): the same answers on glibc and musl. sh NAME WANT
# runs the script from stdin as sh (lines joined by spaces)
sh_() { tn=$1 tw=$2; cat > s.sh; got=$(timeout 15 "$D" s.sh </dev/null 2>&1; echo "/$?"); got=$(printf %s "$got" | tr '\n' ' ' | sed 's, */\([0-9]*\) *$,/\1,')
  if [ "$got" = "$tw" ]; then echo "ok $tn"; else echo "BAD $tn: want '$tw' got '$got'"; bad=1; fi; }
# leftmost-longest, back-references in BRE and ERE, GNU \w \b \< \> \B \` after an offset (REG_STARTEND sees the
# character before it), an empty match after a match, grep -o and -w
sh_ regex-posix "abcd aa aa X |ab |cd |ab| |cd| ab| cd| a-b-c Xaa x_y_ xaxcxaxcx two one foo,foo, 1,22,333, abc/0" <<'E'
printf 'abcd\n' | grep -oE 'ab|abcd'
printf 'aa\nab\n' | grep -E '(a)\1'
printf 'aa\nab\n' | grep '\(a\)\1'
printf 'abab\n' | sed -E 's/(ab)\1/X/'
printf 'ab cd\n' | sed 's/\</|/g'
printf 'ab cd\n' | sed 's/\b/|/g'
printf 'ab cd\n' | sed 's/\>/|/g'
printf 'abc\n' | sed 's/\B/-/g'
printf 'aaa\n' | sed 's/\`a/X/g'
printf 'xay\n' | sed -E 's/a|$/_/g'
printf 'abcabc\n' | sed 's/b*/x/g'
printf 'one two\n' | sed -E 's/(\w+) (\w+)/\2 \1/'
printf 'foo foobar barfoo foo\n' | grep -ow foo | tr '\n' ,; echo
printf 'a1b22c333\n' | grep -oE '[0-9]+' | tr '\n' ,; echo
expr abcabc : '\(abc\)\1'
E
# UTF-8: a byte that is no UTF-8 is matched by nothing but itself (the line still matches up to it, as glibc), . is
# one character, case and \w know é; \>$ and \b\b (word boundary and line end at one place); . does not match NUL
sh_ regex-utf8 "X370cd 0 1 |ab370cd| ÄB É,é, héllo,wörld, 1 1 1 x 1/0" <<'E'
export LC_ALL=C.UTF-8
printf 'ab\370cd\n' | sed 's/^a.*/X/' | od -An -c | tr -d ' \\n\n'; echo
printf 'ab\370cd\n' | grep -c 'b.c'
printf 'ab\370cd\n' | grep -c "$(printf 'b\370c')"
printf 'ab\370cd\n' | sed 's/\b/|/g' | od -An -c | tr -d ' \\n\n'; echo
printf '\303\204B\n' | grep -i "$(printf '\303\244b')"
printf '\303\211t\303\251\n' | grep -io "$(printf '\303\251')" | tr '\n' ,; echo
printf 'h\303\251llo w\303\266rld\n' | grep -o '\w*' | tr '\n' ,; echo
printf 'x\303\251y\n' | grep -c '^x.y$'
printf 'x\303\251y\n' | LC_ALL=C grep -c '^x..y$'
printf 'ab x\n' | grep -c 'x\>$'
printf 'ab x\n' | grep -o '\w\b\b$'
# . matches NUL, as in GNU grep -a (glibc's regexec would not)
printf 'a\000b\n' | grep -ac 'a.b'; true
E
# back-references to an alternation, + with an empty last pass, . before a literal after é (the engine's must-string
# start), glibc's messages, a deep back-reference that fails instead of overflowing the stack
sh_ regex-engine "aa bb ab 1 1 Invalid regular expression Unmatched ( or \( Unmatched \{ Invalid back reference 1 grep: regular expression: Memory exhausted 2/0" <<'E'
printf 'aa\nab\nbb\n' | grep -E '(a|b)\1'
printf 'aabab\n' | sed -E 's/^()(aab|a?.?)+\1$/\2/'
printf 'r\303\251sum\303\251\n' | LC_ALL=C.UTF-8 grep -cE 'r.sum.'
printf 'r\303\251sum\303\251\n' | LC_ALL=C.UTF-8 grep -c '.su'
grep '[' /dev/null 2>&1 | sed 's/.*: //'
grep -E '(' /dev/null 2>&1 | sed 's/.*: //'
printf 'a{b\n' | sed -E 's/a{b/X/' 2>&1 | sed 's/.*: //'
grep '\1' /dev/null 2>&1 | sed 's/.*: //'
awk 'BEGIN { s = "a"; for (i = 0; i < 12; i++) s = s s; print s s }' > big
grep -c '^\(.*\)\1$' big
awk 'BEGIN { s = "a"; for (i = 0; i < 17; i++) s = s s; print s s }' > big
grep -c '^\(.*\)\1$' big; echo $?
E
# the regex review: a start inside a character (sed's s///g steps a byte after an empty match), a
# back-reference to a group of another branch (it read before the string), a byte that is no UTF-8 inside é, a
# back-reference that backtracks too long (REG_ESPACE ends the utility, status 2), a {0} group's back-reference,
# case-insensitive back-references, BRE x*\? and x\{2\}\+ as glibc, grep -o past an empty match the engine found
# after a character it skipped (the search began inside 😀)
sh_ regex-review "[éa b|É|b|A Invalid back reference 2 0 grep: regular expression: Memory exhausted 2 0 1 1 Y Y emoji here/0" <<'E'
export LC_ALL=C.UTF-8
printf '\303\251a\n' | sed 's/\</[/g'
printf 'b\303\211bA\n' | sed 's/\B/|/g'
printf 'b\n' | grep -oE '()x|\1' 2>e; r=$?; sed 's/.*: //' e; echo $r
printf 'caf\303\251\n' | grep -c "$(printf '\251')"
printf 'ab%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 > s; echo c >> s
grep -cE '(.*)+\1' s; echo $?
printf 'aa\n' | grep -cE '(a*){0}a\1'
printf 'aA\n' | grep -ci '\(a\)\1'
printf 'b\n' | grep -c 'x*\?'
printf 'xxxx\n' | sed 's/x\{2\}\+/Y/'
printf 'xxy\n' | sed 's/x*\?y/Y/'
printf 'emoji \360\237\230\200 here\n' | grep -o '[[:alpha:]]*'
E
# a second review, against GNU grep, sed and bash: an alternation's group takes the first branch after which the
# rest matches (glibc), a negated set ignoring case holds a character only when no case of it is in the set, [:upper:]
# ignoring case is [:alpha:], back-references ignoring case compare either case (Σς), grep -w tries only word starts
# (a long run of digits before a letter was cubic)
sh_ regex-gnu "http s://example a|bb 1 Éé 中 1 22/0" <<'E'
export LC_ALL=C.UTF-8
printf 'https://example\n' | sed -E 's#^(http|https)(.*)#\1 \2#'
printf 'abb\n' | sed -E 's/(a|ab)(b*)$/\1|\2/'
printf '\303\211\303\251\n' | grep -Eio '[^[:upper:]]+'; echo $?
printf '\303\211\303\251\n' | sed 's/[^[:upper:]]/X/Ig'
printf '\344\270\255\n' | grep -iEo '[[:upper:]]+'
printf '\316\243\317\202\n' | grep -ciE '(.)\1'
awk 'BEGIN { while (i++ < 20000) printf "1"; print "x 22" }' | grep -Eow '[0-9]+'
E
# an optional or repeated alternation reads its branches in order too ((http|https)?, (a|ab)*), an
# empty first branch is tried after the second, x{1,n}'s first copy takes the most, . matches NUL; a long line is
# still read in linear time (each choice reads on only until the options differ)
sh_ regex-gnu2 "[http][s://e] [a][b] [a][b] [ab][] [+49][123] [aaaa] [a]  78 78 78 78 78 0a  58 0a [b][5]/0" <<'E'
export LC_ALL=C.UTF-8
echo https://e | sed -E 's/^(http|https)?(.*)$/[\1][\2]/'
echo ab | sed -E 's/^(a|ab)?(.*)$/[\1][\2]/'
echo aab | sed -E 's/^(a|ab)*(.*)$/[\1][\2]/'
echo ab | sed -E 's/^(ab|a)?(.*)$/[\1][\2]/'
echo +49123 | sed -E 's/^(|\+49)(.*)$/[\1][\2]/'
echo aaaa | sed -E 's/^(a*a){1,2}$/[\1]/'
echo aaaa | sed -E 's/^(a*a){0,2}(a)$/[\1]/'
printf 'ab\0cd\n' | sed 's/./x/g' | od -An -tx1
printf 'a\0b\n' | sed -E 's/a.b/X/' | od -An -tx1
awk 'BEGIN { while (i++ < 100000) printf "ab"; print "" }' | sed -E 's/^(a|b)*(.*)$/[\1][\2]/' | awk '{ print substr($0, 1, 3) "[" length($0) "]" }'
E
# the GNU submatch reading is bounded by the work of the match itself (then the old reading): long lines, a
# 40-word alternation, nested stars, 200 alternatives; each well under the 15 s limit (about 3 s in all)
sh_ regex-gnu-time "z ab 1 word02 [x] [] x/0" <<'E'
export LC_ALL=C.UTF-8
awk 'BEGIN { while (i++ < 250000) printf "x=1,"; print "z" }' | sed -E 's/^([^,]*,)*(.*)$/\2/'
awk 'BEGIN { while (i++ < 200000) printf "ab"; print "" }' | sed -E 's/^(a*b)*$/\1/'
w=$(awk 'BEGIN { for (i = 1; i <= 40; i++) printf "%sword%02d", (i > 1 ? "|" : ""), i }')
awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "word%02d word%02d word%02d tail\n", i % 40 + 1, i * 7 % 40 + 1, i * 3 % 40 + 1 }' > wl
sed -E "s/^(($w) )+(.*)\$/\\3/" wl | sort -u | wc -l | tr -d ' '
sed -E "s/($w) ($w)/\\2 \\1/g" wl | awk 'NR == 1 { print $2 }'
awk 'BEGIN { printf "x"; while (i++ < 20000) printf "a"; print "" }' | sed -E 's/^.*(a*d|x)a*$/[\1]/'
p=$(awk 'BEGIN { for (i = 1; i <= 200; i++) printf "%sa*x", (i > 1 ? "|" : "") }')
awk 'BEGIN { while (i++ < 50000) printf "a"; print "" }' | sed -E "s/^($p|a*)(.*)\$/[\\2]/"
n=$(awk 'BEGIN { for (i = 0; i < 300; i++) printf "("; printf "a"; for (i = 0; i < 300; i++) printf ")*" }')
echo aaa | sed -E "s/^$n\$/x/"
rm -f wl
E
t run-status "3/0" <<'E'
println(run { sh -c 'exit 3' }.status())
E
t run-lines "2:b/0" <<'E'
var n = 0
var last = ""
for (l in run { printf 'a\nb\n' }.lines()) { n++; last = l }
println("$n:$last")
E
t run-expr "4/0" <<'E'
println(run { echo ${2 + 2} })
E
t run-mods "in /tmp/0" <<'E'
println("in " + run { pwd }.cwd("/tmp").text())
E
t run-env "clang/0" <<'E'
println(run { sh -c 'echo $CC' }.env([CC: "clang"]).text())
E
t run-input "a b/0" <<'E'
println(run { sort }.input("b\na\n").lines().joinToString(" "))
E
t run-ignored-answer "s:1: the answer of .ok() is ignored [E24]/2" <<'E'
run { true }.ok()
E
t run-refused "s:1: 'cd' is not a command here; use .cwd(dir) on the block [E19]/2" <<'E'
run { cd /tmp }
E
t run-catch "caught 1/0" <<'E'
try { run { false } } catch (e) { println("caught", e.status) }
E
t run-braces "{} x/0" <<'E'
run { echo {} '}' | tr -d "'" | head -c 2 }
println(" x")
E
t run-nested "n=3/0" <<'E'
println(run { echo n=$(echo 3) })
E
t env "v/0" <<'E'
env.DSH_T = "v"
println(run { sh -c 'echo $DSH_T' })
E

t run-stream "a b c 3 broke/0" <<'E'
var n = 0
for (l in run { printf 'a\nb\nc\n' }) { n++; print(l + " ") }
println(n)
for (l in run { yes }) { if (l == "y") break }
println("broke")
E
t run-stream-fail "x s:1: sh: exit status 3 note: a streamed command's standard input is closed: if it reads one, give it .input(text)/3" <<'E'
for (l in run { sh -c 'echo x; exit 3' }) println(l)
E

# sql { }: SQLite
t sql-select "[[a: 1, b: x]]/0" <<'E'
println(sql { select 1 as a, 'x' as b })
E
t sql-params "[[v: 3, s: it's]]/0" <<'E'
val n = 3
val s = "it's"
println(sql { select $n as v, ${s} as s })
E
t sql-injection "1 [[n: 2]]/0" <<'E'
val evil = "x'); drop table t; --"
sql {
  create table t(a);
  insert into t values ($evil);
}
println(sql { select count(*) as n from t }[0].n)
sql { insert into t values ('ok') }
println(sql { select count(*) as n from t })
E
t sql-db "2 a,b/0" <<'E'
val db = sqlite.memory()
sql(db) { create table p(name text) }
for (n in ["a", "b"]) sql(db) { insert into p values ($n) }
val rows = sql(db) { select name from p order by name }
println(rows.size, rows.map { it.name }.joinToString(","))
E
t sql-error-line "s:4: sql: no such column: nope/1" <<'E'
sql {
  create table t(a);
  select a,
    nope from t
}
E
t sql-incomplete "s:4: sql: incomplete input/1" <<'E'
sql {
  create table t(a);
  insert into t values (1);
  select a from
}
E
t sql-quotes "[[x: a}b, y: 1]]/0" <<'E'
println(sql { select 'a}b' as x, /* } */ 1 as y -- }
})
E
t sql-own-params "s:1: the block binds its own parameters: write \$name or \${ expression } [S3]/2" <<'E'
sql { select ? }
E
t sql-attach "s:1: sql: not authorized/1" <<'E'
sql { attach database '/tmp/x.db' as x }
E
t sql-null "[[a: null, b: 2]] true/0" <<'E'
val r = sql { select null as a, 2 as b }
println(r, r[0].a == null)
E
t sql-file "1/0" <<'E'
val db = sqlite.open("f.db")
sql(db) { create table if not exists t(a); insert into t values (1) }
db.close()
println(sql(sqlite.open("f.db", "r")) { select count(*) as n from t }[0].n)
E
t sql-list-param "s:2: sql: a list cannot be a parameter; a list is a parameter only as the whole of an IN list: x in (\$xs)/1" <<'E'
val l = [1]
sql { select $l }
E
# a block that ends its own transaction: the error names the line of db.transaction, uncaught too
t sql-tx-self-commit "s:3: db.transaction: the block ended the transaction itself (COMMIT or ROLLBACK in sql { }); the block commits when it ends and rolls back on an error: throw to roll back/1" <<'E'
val db = sqlite.memory()
sql(db) { create table t(a) }
db.transaction {
  sql(db) { insert into t values (1) }
  sql(db) { commit }
}
E
# an IN list is one JSON text: text that is not UTF-8 is refused naming the element; bound alone it is TEXT as before
t sql-in-not-utf8 "[[n: 2]] sql: IN ( ): element 1 is text that is not UTF-8, which the list (one JSON text) cannot carry; bind it alone (x = \$v), or convert it first [[v: 1]]/0" <<'E'
val bad = "a" + Bytes.of(255).toText()
println(sql { select length($bad) as n })
try { sql { select 1 where 1 in (${["ok", bad]}) } } catch (e) { println(e.message) }
println(sql { select 1 as v where 'é' in (${["é"]}) })
E
# scalar(): two columns of one name are two columns; a list changed after the query holds no row
t sql-scalar-columns "sql: scalar() needs exactly one column, and the row has 2, some with the same name (a); select one value, or use one() sql: scalar() needs exactly one column, and the row has 2, some with the same name (1); select one value, or use one() sql: scalar() needs a row, and the list holds an integer (it was changed after the query) sql: scalar() needs a row, and the list holds null (it was changed after the query) 7/0" <<'E'
try { sql { select 1 as a, 2 as a }.scalar() } catch (e) { println(e.message) }
try { sql { select 1, 1 }.scalar() } catch (e) { println(e.message) }
val r = sql { select 1 }; r.clear(); r.add(42)
try { r.scalar() } catch (e) { println(e.message) }
r.clear(); r.add(null)
try { r.scalar() } catch (e) { println(e.message) }
println(sql { select 7 }.scalar())
E
# two columns of one name (a join's id): one(), firstOrNull() and a loop over the rows refuse them, naming the column
# and AS; scalar() keeps its message; aliased columns pass
t sql-dup-columns "s:3: sql: one(): the query gives more than one column named \"id\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …) s:4: sql: firstOrNull(): the query gives more than one column named \"id\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …) s:5: sql: firstOrNull(): the query gives more than one column named \"id\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …) s:6: sql: a for loop over the rows: the query gives more than one column named \"x\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …) sql: scalar() needs exactly one column, and the row has 2, some with the same name (x); select one value, or use one() s:8: sql: a for loop over the rows: the query gives more than one column named \"x\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …) [a_id: 1, b_id: 1] [x: 1, y: 2] [x: 1, y: 2] 3 1/0" <<'E'
sql { create table a(id, n); create table b(id, m); insert into a values (1, 'x'); insert into b values (1, 'y') }
val r = sql { select 1 as x, 2 as x }
try { println(sql { select * from a join b on a.id = b.id }.one()) } catch (e) { println(e) }
try { println(sql { select a.id, b.id from a, b }.firstOrNull()) } catch (e) { println(e) }
try { println(sql { select a.id, b.id from a, b where 0 }.firstOrNull()) } catch (e) { println(e) }
try { for (x in sql { select 1 as x, 2 as x }) println(x) } catch (e) { println(e) }
try { r.scalar() } catch (e) { println(e.message) }
try { for (x in r) println(x) } catch (e) { println(e) }
println(sql { select a.id as a_id, b.id as b_id from a, b }.one())
for (x in sql { select 1 as x, 2 as y }) println(x)
println(sql { select 1 as x, 2 as y }.firstOrNull(), sql { select 3 as x }.scalar())
println(r.size)
E
# stdout and stderr are objects to ask isTty() beside stdin.isTty() and isTty(stream); a bare isTty() stays refused;
# a top-level val of either name still takes its place
t stream-istty "false false false false stdout stderr a stdout has no method 'println' false 5 5/0" <<'E'
println(stdout.isTty(), stderr.isTty(), isTty("stdout"), stdin.isTty())
println(stdout, stderr)
try { stdout.println("x") } catch (e) { println(e.message) }
fun f() = stderr.isTty()
fun g() = stdout
val stdout = run { echo 5 }.text()
println(f(), stdout, g())
E
# only the whole of an IN list takes a list: not min(…), a word that ends in "in", nor one of several values
t sql-in-slot "3 a list a list a list/0" <<'E'
val l = [1, 2, 3]
println(sql { select count(*) from (select 1 union all select 2 union all select 3) as v where 1 in
  ( $l ) or 2 IN(${l}) }.scalar())
for (f in [{ sql { select min($l) } }, { sql { select 1 where 1 in ($l, 2) } }, { sql { select 1 where 1 in ((${l})) } }]) { try { f() } catch (e) { println(e.message.substringAfter("sql: ").substringBefore(" cannot")) } }
E
# the IN slot and the name check look at SQL's tokens: a comment ending in "in" or "from" is not one
t sql-in-slot-comments "[[v: 5]] [[v: 5]] [[v: 1]] [[v: 1]] [[v: 5]] a list/0" <<'E'
val xs = [1, 2]
val one = 5
println(sql { select -- ends with in
  ($one) as v })
println(sql { select /* in */ ($one) as v })
println(sql { select 1 as v where 1 in /* c */ ($xs) })
println(sql { select 1 as v where 2 IN
  -- comment
  ( $xs ) })
println(sql { select -- from
  $one as v })
try { sql { select -- ends with in
  ($xs) } } catch (e) { println(e.message.substringAfter("sql: ").substringBefore(" cannot")) }
E

t sql-stream "r0 r1 r2 4 [x: 7]/0" <<'E'
val db = sqlite.open("t.db")
sql(db) { create table t(a, b) }
for (i in 0 until 5) sql(db) { insert into t values ($i, ${"r" + i}) }
var n = 0
for (row in sql(db) { select a, b from t order by a }) { n++; if (row.a == 3) break; print(row.b + " ") }
println(n)
sql(db) { insert into t values (5, 'after the break') }
for (row in sql(db) { create table u(x); insert into u values (7); select x from u }) println(row)
for (row in sql(db) { insert into u values (8) }) println("none")
E
t sql-stream-error "s:3: sql: no such column: nope/1" <<'E'
for (row in sql {
  create table t(a);
  select nope from t
}) println(row)
E
t sql-lock "locked 2/0" <<'E'
val a = sqlite.open("l.db")
val b = sqlite.open("l.db")
b.busyTimeout(0.05)
sql(a) { create table t(x); begin; insert into t values (1) }
try { sql(b) { insert into t values (2) } } catch (e) { println(if (e.message.endsWith("database is locked")) "locked" else e.message) }
sql(a) { commit }
sql(b) { insert into t values (2) }
println(sql(a) { select count(*) as n from t }[0].n)
E
t sql-journal-cwd "1/0" <<'E'
run { mkdir -p sub }
val db = sqlite.open("sub/j.db")
sql(db) { create table t(x); insert into t values (1) }
println(sql(sqlite.open("sub/j.db", "r")) { select count(*) as n from t }[0].n)
E
t sql-symlink "s:2: sqlite.open: sl.db: a symbolic link/1" <<'E'
run { ln -s sf.db sl.db }
sqlite.open("sl.db")
E
t sql-missing "s:1: sqlite.open: none.db: No such file or directory/1" <<'E'
sqlite.open("none.db", "rw")
E
# Ctrl-C stops a long statement: status 130 within a second of the signal. The signal comes from dialectsh's own
# timeout: the host's differs (uutils coreutils 0.10 ends 137 here, GNU coreutils 130)
cancel() { cat > s.dsh; s=$(date +%s%N); "$D" -c 'exec timeout --preserve-status -k 5 -s INT 1 "$@"' sh "$D" s.dsh </dev/null >/dev/null 2>&1; st=$?; ms=$(( ($(date +%s%N) - s) / 1000000 ))
  if [ $st = 130 ] && [ $ms -lt 2500 ]; then echo "ok cancel $1"; else echo "BAD cancel $1: status $st after $ms ms"; bad=1; fi; }
cancel sql <<'E'
sql { with recursive c(x) as (select 1 union all select x + 1 from c) select count(*) from c }
E
cancel sql-rows <<'E'
try { for (r in sql { with recursive c(x) as (select 1 union all select x + 1 from c) select x from c }) { } } catch (e) { println("caught") }
E

# sh { }: POSIX sh islands, dialectsh's own sh
t sh-args "3 [wo rld] 1 2/0" <<'E'
val who = "wo rld"
println(sh(who, [1, 2]) { echo "$# [$1] $2 ${3}" })
E
t sh-braces "a}b}here } y/0" <<'E'
sh {
  for i in a b; do printf '%s}' "$i"; done
  cat <<END
here }
END
}
sh { case x in x) echo y;; esac # } in a comment
}
E
t sh-methods "envd 4 no/0" <<'E'
println(sh { echo "$X" }.env([X: "envd"]).text(), sh { exit 4 }.status())
if (!sh { [ -n "$1" ] }.ok()) println("no")
E
# Where a seccomp filter refuses unshare(CLONE_FILES | CLONE_FS) (some container runners), strands run as processes:
# the cases that test thread strands skip there, with the reason, rather than fail.
printf '%s\n' 'local S=R.newstate() R.cur=S S.dialect="sh" R.eval(S,"(true)") print(vp.nounshare() and "processes" or "threads")' > strands.lua
strands=$(env -u DSH_POLICY -u DSH_UNTRUSTED "${STRANDS_BIN:-$D}" --dialect lua strands.lua 2>&1)
# $$ in a block is the process's pid (a real child's $PPID), in its $( ) and ( ) too; $PPID is the process's parent
if [ "$strands" = processes ]; then echo "skip sh-pid (unshare refused: a strand is a process, so a child's PPID is the strand's pid)"; else
t sh-pid "same ppid/0" <<'E'
sh { p=$(/bin/sh -c 'echo $PPID'); q=$(echo $$); r=$( (echo $$) ); [ "$$" = "$p" ] && [ "$q" = "$$" ] && [ "$r" = "$$" ] && echo same }
sh { [ "$PPID" = "$(/bin/sh -c 'cut -d" " -f4 /proc/$PPID/stat')" ] && echo ppid }
E
fi
# the script's $$ and $PPID in a block that is a process of its own (the last stage is not exec'd afresh), and a
# PPID in the block's environment does not replace them
for nu in "" 1; do ( if [ -n "$nu" ]; then export DSH_NOUNSHARE=1; else unset DSH_NOUNSHARE; fi; t "sh-pid-script${nu:+-nounshare}" "same same same/0" <<'E'
val me = "${script.pid} ${script.ppid}"
sh { [ "$$ $PPID" = "$ME" ] && echo same }.env([ME: me])
if (sh { echo "$$ $PPID" }.text() == me) println("same")
if (sh { echo "$$ $PPID" }.env([PPID: "bogus"]).text() == me) println("same")
E
exit $bad ) || bad=1; done
t sh-fail "ok s:2: sh: exit status 3/3" <<'E'
println(sh { echo ok })
sh { exit 3 }
E
t sh-syntax "s:3: sh: syntax error: \"then\" unexpected/1" <<'E'
println("not reached")
sh {
  if then
}
E
t sh-line "s:3: sh: syntax error: \"then\" unexpected/1" <<'E'
println("x")
sh { echo a
  if then; }
E

# re { }: regular expressions
t re-methods "true true false 12-34 2 7 [12-34, 12, 34] [1-2, 3-4]/0" <<'E'
val r = re { (\d+)-(\d+) }
val m = r.find("a 12-34 b")
println(r.containsMatchIn("a 12-34 b"), r.matches("12-34"), r.matches("x12-34"), m.value, m.start, m.end, m.groups, r.findAll("1-2 3-4").map { it.value })
E
t re-replace "[a, b, c] -a-b-c- fOO/0" <<'E'
println(re { \s+ }.split("a  b c"), re { x* }.replace("abc", "-"), re { o }.replace("foo", { it.value.uppercase() }))
E
t re-literal-value '^(?:a\.b)$ true false true/0' <<'E'
val dot = "a.b"
val lit = re { ^${dot}$ }
println(lit, lit.matches("a.b"), lit.matches("axb"), re { ${lit}|z }.matches("z"))
E
t re-scoped-extended "true true yes false false no true/0" <<'E'
val r = re { ((?x)a b)c }
val anchored = re { \A((?x)a b)c\z }
for (s in ["abc", "abc\n"]) println(anchored.containsMatchIn(s), r.matches(s), when (s) { r -> "yes"; else -> "no" })
println(re { a|abc }.matches("abc"))
E
t re-extended "[key = v, key, v] true/0" <<'E'
val kv = re {
  ^ (\w+)     # a key }
  \s* = \s*
  (.*) $
}
println(kv.find("key = v").groups, re { a{2} [}] }.matches("aa }"))
E
t re-bad "s:2: re: missing closing parenthesis (at 3)/1" <<'E'
println("not reached")
val r = re { a(b }
E
t re-no-args "s:1: 're' takes no arguments; write re { … } [D14]/2" <<'E'
val r = re("i") { a }
E

# awk { }: dialectsh's own awk; values as variables through the environment
t awk-vars "[b, c] a\\tb \"q\"/0" <<'E'
run { printf 'a 1\nb 5\nc 9\n' > af }
println(awk([min: 3], "af") { $2 > min { print $1 } }.lines())
println(awk([v: 'a\\tb "q"']) { BEGIN { print v } })
E
t awk-input "6 2 lines/0" <<'E'
println(awk { { s += $2 } END { print s } }.input("1 2\n3 4\n"))
awk(["af"]) {
  # a } in a comment
  END { printf "%d lines\n", NR - 1 }
}
E
t awk-line "awk: syntax error at source line 3  context is    print x >>>  +* <<<  2 } awk: illegal statement at source line 3 s:1: awk: exit status 2/2" <<'E'
awk {
  BEGIN { x = 1
  print x +* 2 }
}
E
t awk-badvar "s:1: awk: variable names are words, not a b/1" <<'E'
awk(["a b": 1]) { BEGIN { } }
E

# json { }: JSON in place, values by ${ }
t json-value "[name: xé\", n: 4, dyn: [1, 2.5, -300, true, null, [:]], empty: []] 2.5 [1, [a: }]] [dyn: 1]/0" <<'E'
val n = 3
val k = "dyn"
val v = json {
  "name": "xé\"",
  "n": ${n + 1},
  ${k}: [1, 2.5, -3e2, true, null, {}],
  // a comment line
  "empty": []
}
println(v, v.dyn[1], json { [1, {"a": "}"}] }, json { ${k}: 1 })
E
t json-error "s:3: no ',' before ']' in JSON [J2]/2" <<'E'
val v = json {
  "a": 1,
  "b": [1,]
}
E
t json-text '{"a":[1,2.5,null],"s":"q\"\n"} true 2/0' <<'E'
val v = json { "a": [1, 2.5, null], "s": "q\"\n" }
println(v.toJson(), v.toJson().parseJson() == v, run { echo '{"k": [1,2]}' }.parseJson().k[1])
E
t json-parse-error "s:1: parseJson: line 1, column 2: a key (a string) expected/1" <<'E'
"{bad".parseJson()
E
# JSON text is UTF-8: half a surrogate pair and a stray byte are refused, so parseJson's text is text toJson writes
t json-parse-utf8 "column 2: \\uD800 is half column 6: \\uD83D is half a😀b \"a😀b\" column 4: byte 0xFF is not UTF-8,/0" <<'E'
for (t in ["\"\\uD800\"", "[1, \"\\uD83D\\u0041\"]", "\"a\\uD83D\\uDE00b\"", "\"ab" + Bytes.of(255).toText() + "\""]) {
  try { val v = t.parseJson(); println(v, v.toJson()) } catch (e) { println(e.message.substringAfter("line 1, ").substringBefore(" of a UTF-16").substringBefore(" and JSON")) }
}
E

# literals longer than Lua's register limit
"$D" --dialect lua -c 'local function rep(n, f) local t = {} for i = 0, n-1 do t[#t+1] = f(i) end return table.concat(t, ", ") end
print("val xs = [" .. rep(300, function() return "1" end) .. "]")
print("val m = [" .. rep(200, function(i) return "k"..i..": "..i end) .. "]")
print('\''val j = json { "l": ['\'' .. rep(250, function() return "2" end) .. '\''], '\'' .. rep(120, function(i) return '\''"k'\''..i..'\''": '\''..i end) .. '\'' }'\'')
print("println(xs.size, m.size, m.k199, j.l.size, j.count())")' | t long-literals "300 200 199 250 121/0"

# task and watch
# tk NAME WANT ARGS…: the build script b.dsh (written once below) with arguments
tk() { n=$1 w=$2; shift 2; got=$(timeout 15 "$D" b.dsh "$@" </dev/null 2>&1; echo "/$?"); got=$(printf %s "$got" | sed "s,[^ ]*b\.dsh:,b:,g" | tr '\n' ' ' | sed 's, */\([0-9]*\) *$,/\1,')
  if [ "$got" = "$w" ]; then echo "ok task $n"; else echo "BAD task $n: want '$w' got '$got'"; bad=1; fi; }
mkdir -p tsrc; echo x > tsrc/a.in
cat > b.dsh <<'E'
task("gen", inputs = ["tsrc/*.in"], outputs = ["t.gen"], desc = "makes t.gen") { run { touch t.gen }; println("gen") }
task("build", deps = ["gen"], inputs = ["t.gen"], outputs = ["t.out"]) {
  run { touch t.out }
  println("build")
}
task("all", deps = ["build", "gen"]) { println("all") }
task("loop1", deps = ["loop2"]) { }
task("loop2", deps = ["loop1"]) { }
E
tk list "gen  makes t.gen build all loop1 loop2/0"
tk order "gen build all/0" all
tk uptodate "gen: up to date build: up to date all/0" all
sleep 0.05; touch tsrc/a.in
tk rebuild "gen build/0" build
tk cycle "b:8: task cycle: loop1 -> loop2 -> loop1/1" loop1
tk unknown "b:8: no task nope; tasks: gen, build, all, loop1, loop2; a value for a task goes after -- (dialectsh f.dsh release -- minor) or as name=value, and the task reads it from args/1" nope
# task names before -- and without =, all checked before any runs; a missing input is an error; an aggregate task; a watch body's value
cat > b.dsh <<'E'
task("release") { println("release ${args}") }
task("build", inputs = ["src9/*.cc"], outputs = ["out9.txt"]) { run { touch out9.txt } }
task("lit", inputs = ["missing9.txt"], outputs = ["out9.txt"]) { run { touch out9.txt } }
task("default", deps = ["release"])
task("a=b") { println("ran a=b") }
E
touch out9.txt
tk args-dashdash "release [release, --, minor]/0" release -- minor
tk args-eq "release [release, bump=minor]/0" release bump=minor
tk aggregate "release []/0"
tk args-eqtask "ran a=b/0" a=b
tk args-unknown "b:5: no task minor; tasks: release, build, lit, default, a=b; a value for a task goes after -- (dialectsh f.dsh release -- minor) or as name=value, and the task reads it from args/1" release minor
tk input-glob "b:5: task build: the inputs src9/*.cc match no file/1" build
tk input-missing "b:5: task lit: the input missing9.txt does not exist; a task that makes it goes in deps = [\"…\"]/1" lit
t task-twice "s:2: task a is defined twice/1" <<'E'
task("a") { }
task("a") { }
E
printf 'int main(void){return 0;}\n' > mk.c
printf '%s\n' 'make {' '  mkapp: mk.o' '  	cc -o mkapp mk.o' '  %.o: %.c' '  	@echo compile $<' '  	@cc -c -o $@ $<' '}' 'task("default", deps = ["mkapp"]) { println("built " + run { ls mkapp }) }' | t make-block "compile mk.c cc -o mkapp mk.o built mkapp/0"
printf '%s\n' 'make {' '  mkapp: mk.o' '  	cc -o mkapp mk.o' '  %.o: %.c' '  	@cc -c -o $@ $<' '}' 'task("default", deps = ["mkapp"]) { println("again") }' | t make-block-uptodate "again/0"
t make-block-error "s:3: make: extraneous 'endif'/1" <<'E'
println("not reached")
make {
  endif
}
E
# watch: the body gets the changed files; false ends it
echo a > w1.txt
printf 'watch(["w*.txt"]) { ch -> println("changed", ch); false }\nprintln("stopped")\n' > w.dsh
(timeout 10 "$D" w.dsh </dev/null > w.out 2>&1 & sleep 0.8; echo b >> w1.txt; wait)
if [ "$(tr '\n' ' ' < w.out)" = "changed [w1.txt] stopped " ]; then echo "ok watch"; else echo "BAD watch: $(cat w.out)"; bad=1; fi
# ** in task inputs and watch, as in glob()
mkdir -p gs/d/e; echo x > gs/d/e/a.c
cat > b.dsh <<'E'
task("deep", inputs = ["gs/**/*.c"], outputs = ["deep.out"]) { run { touch deep.out }; println("deep") }
E
tk glob-deep "deep/0" deep
tk glob-deep-uptodate "deep: up to date/0" deep
sleep 0.05; touch gs/d/e/a.c
tk glob-deep-rebuild "deep/0" deep
printf 'watch(["gs/**/*.c"]) { ch -> println("changed", ch); false }\n' > w.dsh
(timeout 10 "$D" w.dsh </dev/null > w.out 2>&1 & sleep 0.8; echo b >> gs/d/e/a.c; wait)
if [ "$(tr '\n' ' ' < w.out)" = "changed [gs/d/e/a.c] " ]; then echo "ok watch-deep"; else echo "BAD watch-deep: $(cat w.out)"; bad=1; fi

t block-values "yes 9 a}b 1 true 2/0" <<'E'
if (true) run { echo yes } else run { echo no }
val _ = 9; for (x in [0]) println(x + 9)
sh { echo a}b }
awk { BEGIN { print ("#" ~ /#/) } }
println(re { (?#})a }.matches("a"))
awk { BEGIN { x = 4 / 2; print x } }
E
t sql-interp-lines "s:5: sql: no such column: nope/1" <<'E'
sql {
select ${
1
};
select nope;
}
E
t json-leading-zero "s:1: JSON numbers have no leading zero [J2]/2" <<'E'
println(json { 01 })
E

# jq { }: in-process jq over dsh values
t jq-filter "[b, c] 15 [2] [[a: 1, b: 5, c: 9]]/0" <<'E'
val data = json { "items": [{"name": "a", "n": 1}, {"name": "b", "n": 5}, {"name": "c", "n": 9}] }
val min = 3
println(jq(data) { .items[] | select(.n >= ${min}) | .name })
println(jq(data) { [.items[].n] | add }[0])
println(jq { {x: ${[1, 2]}, s: ${"q\"}"}} | .x | length })
println(jq(data) { .items | map({(.name): .n}) | add })
E
t jq-error "jq: error (at <stdin>:1): boom s:1: jq: exit status 5/5" <<'E'
jq([1]) { error("boom") }
E

# library blocks: import block.NAME from DSH_BLOCK_PATH (examples/blocks/block_csv.lua)
export DSH_BLOCK_PATH=$H/examples/blocks
t libblock-csv "[[name: ann, age: 31], [name: bob, age: 4]] 35/0" <<'E'
import block.csv
val text = "name,age,city\nann,31,\"Brno, CZ\"\nbob,4,Oslo\n"
val people = csv(text) { name, age: int }
println(people, people.map { it.age }.sum())
E
t libblock-needs-import "s:1: unknown name 'csv' [D5]/2" <<'E'
val x = csv("a") { a }
E
t libblock-missing "s:1: no library block 'nope' (block_nope.lua on DSH_BLOCK_PATH) [B2]/2" <<'E'
import block.nope
E
# an error the runtime half raises (DM.failat) names the script's line, not rt_csv.lua
t libblock-failat-script "s:3: csv line 2: age is not an integer: x/1" <<'E'
import block.csv
val text = "name,age\nann,x\n"
println(csv(text) { name, age: int })
E
# only absolute directories; a relative entry (it would name a file under the current directory) is an error
export DSH_BLOCK_PATH=examples/blocks; t libblock-relative "s:1: DSH_BLOCK_PATH: 'examples/blocks' is not an absolute directory; library blocks are read only from absolute ones [B2]/2" <<'E'
import block.csv
E
mkdir -p "$T/badblock"; echo 'return {block = = 1}' > "$T/badblock/block_broken.lua"
export DSH_BLOCK_PATH=$T/badblock; t libblock-syntax "s:1: DSH_BLOCK_PATH: $T/badblock/block_broken.lua:1: unexpected symbol near '=' [B2]/2" <<'E'
import block.broken
E
unset DSH_BLOCK_PATH

export DSH_BLOCK_PATH=$H/t/dsh/blocks
t libblock-sealed "abab abab/0" <<'E'
import block.tamper
println("ab".repeat(2), run { echo abab })
E
unset DSH_BLOCK_PATH
t sql-busy-pragma "s:1: sql: not authorized/1" <<'E'
sql { pragma busy_timeout = 100000 }
E

t fences "an unbalanced { and a lone } here { make with } brace/0" <<'E'
sh {{
  cat <<'EOF'
an unbalanced { and a lone } here
EOF
}}
println(awk {{ BEGIN { print "{" } }})
make {{
  fx:
  	@echo 'make with } brace'
}}
task("default", deps = ["fx"]) { }
E
t fence-line "s:2: sh: syntax error: \"then\" unexpected/1" <<'E'
sh {{
  if then
}}
E

t self-tests "body ok adds BAD fails: s:4: assertion failed: one and one ok commands BAD: 3 tests, 1 failed/1" test <<'E'
fun add(a, b) = a + b
test("adds") { assert(add(1, 2) == 3) }
test("fails") {
  assert(add(1, 1) == 3, "one and one")
}
test("commands") { assert(run { echo hi } == "hi") }
println("body")
E
# exit() in a test ends the run; a failure's message is its text
t test-exit "/3" test <<'E'
test("one") { exit(3) }
test("two") { println("two ran") }
E
t test-messages "BAD a: boom BAD b: [code: 3] BAD c: s:3: false: exit status 1 BAD: 3 tests, 3 failed/1" test <<'E'
test("a") { throw "boom" }
test("b") { throw [code: 3] }
test("c") { run { false } }
E
t tail-line "s:2: index 3 is out of range (size 1)/1" <<'E'
fun f(x) =
  x[3]
println(f([1]))
E

t kinds "s:1: a list has no method 'trim' [D22]/2" <<'E'
println(sql { select 1 }.trim())
E
t kinds-string "s:2: a string has no method 'size'; its length is .length [D22]/2" <<'E'
println("ok")
println("ab".size())
E
t kinds-ok "[a, b] [1] X true/0" <<'E'
println(run { echo a b }.split(" "), sql { select 1 as a }.map { it.a }, "x".uppercase(), re { a }.matches("a"))
E

t named-block-args "s:1: a block takes its arguments in order, not by name [D8]/2" <<'E'
println(jq(opts = 1) { . })
E
t named-sh-special "s:1: IFS is a variable sh itself reads; give the value another name, or set it for the block with .env([IFS: …]) [D8]/2" <<'E'
sh(IFS = ",") { echo }
E
t kinds-empty "s:1: a list has no method 'trim' [D22]/2" <<'E'
println("ran"); [].trim()
E
t test-once "body ok: 1 tests, 0 failed/0" test:x test <<'E'
test("x") { println("body") }
E

t default-explicit-null "guest anonymous anonymous Ada/0" <<'E'
fun label(name: String? = "guest") = name ?: "anonymous"
println(label(), label(null), label(name = null), label("Ada"))
E
# a default is for an omitted argument only: a given null is passed, for every kind of call, and the default does not run;
# library options still take null as absent; copy() agrees with the constructor; getOrDefault keeps a JSON null (spec/10)
t default-null-forms "d null null null P(x=null, y=1) P(x=null, y=1) P(x=null, y=2) P(x=a, y=2) null 0 1, 2 null null null d a s:15: property x of Q is declared String, but its value is null; declare it String? if null is meant/0" <<'E'
fun f(x = "d") = x
val g = f
data class P(val x = "d", val y = 1)
val p = P("a", 2)
println(f(), f(null), f(x = null), g(null), P(null), P(x = null), p.copy(x = null), p.copy())
var calls = 0
fun fb() { calls += 1; return "d" }
fun h(x = fb()) = x
data class Q(val x: String = "d")
println(h(null), calls, [1, 2].joinToString(separator = null))
val m = """{"x":null}""".parseJson()
fun k(x) = x
fun fw(y = null) = f(y)
println(f(m.x), f(m.y), k(m.getOrDefault("x", "d")), k(m.getOrDefault("y", "d")), fw("a"))
try { Q("a").copy(x = null) } catch (e) { println(e) }
E
t default-outer "7 P(x=7) 2 3/0" <<'E'
val x = 7
fun f(x = x) = x
data class P(val x = x)
println(f(), P(), f(2), P(3).x)
E
t lambda-block-value "[hi] 2/0" <<'E'
println([1].map { if (true) run { printf hi }.text() }, { sql { select 2 as a }[0].a }())
E
t lambda-run-stmt "1 2/0" <<'E'
[1, 2].forEach { run { echo $it } }
E
t json-key-brace "[}: 1]/0" <<'E'
println(json { ${"}"}: 1 })
E
t range-loop-int "s:2: a range needs two integers, not a rational; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt()/1" <<'E'
val a = 1.5
for (i in a..2) println(i)
E
t hoist-identity "true 1/0" <<'E'
val saved = f
val x = 1
fun f() = x
println(saved === f, saved())
E
t dup-later "s:2: 'f' is already declared in this block [D3]/2" <<'E'
val f = 1
fun f() = 2
E

# blocks in statements and expressions
t block-chain-stmt "f x/0" <<'E'
run { touch x }
run { ls x }.lines().forEach { println("f " + it) }
E
t block-many-expr "s:3: one pipeline here; end the line above with \\ or | to continue it [E4]/2" <<'E'
val x = run {
  echo a
  echo b
}
E
t block-brace-line "s:2: the '{' of a block stands on the line of its name [D14]/2" <<'E'
val r = sql(sqlite.memory())
{ select 1 }
E

# the generated Lua keeps lines
lines all <<'E'
val x = [
  1,
  2]
fun f(a,
      b) = a +
  b
val s = """
   a
   b
"""
val m = if (x.size > 1) {
  "many"
} else {
  "few"
}
run {
  echo a
  echo b
}
val r = sql {
  select 1
}
val k = when (r.size) {
  1 -> "one"
  else -> "more"
}
sh {
  echo a
}
val p = re {
  a # b
}
E
t runtime-line "s:4: index 9 is out of range (size 2)/1" <<'E'
val x = [
  1,
  2]
println(x[
  9])
E

# one parse into a tree: hoisting, blocks in a string's ${ }, a statement when as a value, named arguments in source order
t hoist "1 P(x=1, y=2) 2/0" <<'E'
println(f())
println(P(1), g(1))
fun f() = 1
data class P(val x, val y = 2)
fun g(x) = x + 1
E
t hoist-ready "12/0" <<'E'
val base = 10
println(g(1))
fun g(x) = h(x) + 1
fun h(x) = x + base
E
t hoist-through "s:1: 'g' is called before line 2 has run: it uses 'base', which gets its value there/1" <<'E'
println(g(1))
val base = 10
fun g(x) = h(x)
fun h(x) = x + base
E
t hoist-later "2 2/0" <<'E'
task("default") { println(f()) }
val k = f
val x = 2
fun f() = x
println(k())
E
t hoist-line "s:4: index 3 is out of range (size 1)/1" <<'E'
println(f())
fun f() {
  val a = [1]
  return a[3]
}
E
t hoist-later-val-nested "s:3: unknown name 'y' [D5]/2" <<'E'
fun f() = 1
if (true) { val y = 1 }
fun g() = y
E
t hoist-twice "s:2: 'f' is already declared in this block [D3]/2" <<'E'
fun f() = 1
fun f() = 2
E
t string-blocks 'a\d+b [a: 1] <hi> x[k: [1, 2]] 3/0' <<'E'
println("a${ re { \d+ } }b", "${ sql { select 1 as a }[0] }", "<${ run { echo hi } }>", """x${ json { "k": [1, ${ 1 + 1 }] } }""", "${ "${ [1, 2, 3].size }" }")
E
t string-block-line "s:2: index 4 is out of range (size 1)/1" <<'E'
val s = "a${
  sql { select 1 }[4] }"
E
t when-value "[a, b] [small, big] [null, 30] 2/0" <<'E'
println([1, 2].map { x -> when (x) { 1 -> "a"; else -> "b" } }, [1, 2].map { if (it > 1) "big" else "small" }, [1, 3].map { when { it > 2 -> { val q = it; q * 10 } } })
val v = if (true) {
  when (1) {
    1 -> 2
    else -> 3
  }
} else 4
println(v)
E
t named-order "BAAB(C) 12z/0" <<'E'
fun f(a, b, c = "(C)") = "$a$b$c"
fun p(x) { print(x); return x }
println(f(b = p("B"), a = p("A")))
println(f(c = "z", a = 1, b = 2))
E
lines tree <<'E'
println(f(b = 2,
  a = 1))
val s = "${ sql {
  select 1 } }"
fun f(a, b) = a + b
data class P(val x)
E

# a value is never lost quietly
t lost-values "[null] 1 2 a null x [null] 1 [3] 2/0" <<'E'
val g = { val a = 1 }
println([g()], [g()].size, [1, g()].size)
println("a", g())
val l = [3]
println([l.forEach { }], [println("x")].size)
println(l, [1, g(), g()].size - 1)
E
t no-value-fun "s:4: 'f' gives no value (its { } body has no return with a value); call it as a statement [D24]/2" <<'E'
fun f() { val a = 1 }
f()
[1].forEach { f() }
println([f()])
E
t no-value-ends-in-exit "no/3" <<'E'
fun die(m) { println(m); exit(3) }
val x = null ?: die("no")
E
t some-return "1 null/0" <<'E'
fun g(n) { if (n > 0) return n }
println(g(1), g(0))
E
t lost-last-line "s:2: the value of this line is lost: a function with { } gives a value only by return; write 'return …', or 'fun add(…) = …' [D23]/2" <<'E'
fun add(a, b) {
  a + b
}
E
t run-in-value-if "yes v=yes w=t 2/0" <<'E'
val c = true
val v = if (c) run { echo yes } else run { echo no }
println(v)
println("v=" + v)
val w = when (c) { true -> run { echo t }; else -> run { echo f } }
println("w=" + w)
fun h(c) = if (c) run { echo 1 } else run { echo 2 }
println(h(false))
E
t run-in-nested-value-if "nested/0" <<'E'
val c = true
val z = if (c) { if (c) run { echo nested } else "1" } else "2"
println(z)
E
t value-if-decl "s:1: a branch of an if used as a value ends in a declaration; its value would be null [D25]/2" <<'E'
val x = if (true) { val a = 1 } else 2
E
t value-if-empty "s:1: an empty branch of an if used as a value; its value would be null [D25]/2" <<'E'
val x = if (true) { } else 2
E
t value-when-assign "s:1: a branch of a when used as a value ends in an assignment; its value would be null [D25]/2" <<'E'
val x = when (1) { 1 -> { var q = 0; q += 1 }; else -> 2 }
E
t value-if-no-else "s:1: an if without else ends a branch of an if used as a value; when no branch runs its value would be null [D25]/2" <<'E'
val y = if (true) { if (false) 1 } else 2
E
t lambda-if-no-else "3 [null, big]/0" <<'E'
val y = if (true) { if (false) 1 else 3 } else 2
println(y, [1, 2].map { if (it > 1) "big" })
E
t start-no-args "s:1: '.start()' takes no arguments, not 1 [E22]/2" <<'E'
val j = run { true }.start(1)
E

# messages speak dsh: no Lua or Lua-shell words
t msg-null "s:2: argument 1 of echo is null; for 'maybe nothing' write \${x?}/1" <<'E'
val x = null
run { echo $x }
E
t msg-empty "s:2: argument 2 of echo is an empty list; for 'maybe nothing' write \${x?}/1" <<'E'
val l = []
run { echo a $l }
E
t msg-map "s:2: a map is not a command argument; give a string or a list/1" <<'E'
val m = [a: 1]
run { echo $m }
E
t msg-hole "s:2: element 1 of a list for a command is null/1" <<'E'
val l = [1, null, 3]
run { echo $l }
E
t msg-dash "s:2: argument 1 of echo starts with '-' (a value is never an option): echo would take it as one, and prints a '--' too; write printf -- '%s\\n' \$x, or \${x!} to pass it as it is/1" <<'E'
val x = "-n"
run { echo "${x}b" }
E
t msg-path "s:2: argument 1 of cat has an empty path component; for 'maybe empty' write \${x?}/1" <<'E'
val x = ""
run { cat a/${x}/b }
E
t msg-input 's:1: element 0 of the input holds a line break; give one string: .input(l.joinToString("\n"))/1' <<'E'
run { cat }.input(["a\nb"]).run()
E
t msg-input-map "s:1: the input is a map, not a list/1" <<'E'
run { cat }.input([a: 1]).run()
E
t msg-env "s:1: .env: 1 is not a variable name/1" <<'E'
run { true }.env([1: 2]).run()
E
t msg-allow "s:1: .allow(n) needs a command name in a pipeline: .allow([grep: 1])/1" <<'E'
run { true | true }.allow(1).run()
E
t msg-timeout "s:1: .timeout needs seconds (a number above 0)/1" <<'E'
run { true }.timeout(-1).run()
E
t msg-sleep "s:1: sleep needs seconds (a number, 0 or more)/1" <<'E'
sleep(-1)
E
t msg-call-null "s:3: 'f' is null, not a function/1" <<'E'
val f = 1
if (true) { val f = null
f() }
E
t msg-call-num "s:2: 'g' is a number, not a function/1" <<'E'
var g = 5
fun h() { g() }
h()
E
for obj in http math Table SecureRandom; do
  t "msg-call-$obj" "s:2: '$obj' is a $obj, not a function/1" <<E

$obj()
E
done
t msg-stack "s:1: too many nested calls (stack overflow); does a function call itself without end?/1" <<'E'
fun f(n) = f(n + 1)
f(1)
E
t msg-stack-caught "s:1: too many nested calls (stack overflow); does a function call itself without end?/0" <<'E'
fun f(n) = f(n + 1)
try { f(1) } catch (e) { println(e) }
E
# the same scripts and more, at levels 2 and 3: none of these words may show
words() { : > words.out; rm -rf w && mkdir w && awk -v RS=@ 'NF { f = sprintf("w/%03d.dsh", ++n); sub(/^\n/, ""); printf "%s\n", $0 > f; close(f) }'
  for f in w/*.dsh; do for u in "" 3; do DSH_UNTRUSTED=$u timeout 15 "$D" "$f" </dev/null >> words.out 2>&1; done; done
  [ "$(ls w | wc -l)" -ge 26 ] && [ "$(grep -c . words.out)" -ge 52 ] || { echo "BAD msg-words: too few scripts ran"; bad=1; return; }
  if grep -n -E "nil|sh\.[a-z]|local '|upvalue '|global '|field '|\.lua:|table|attempt to|:(input|env|allow|timeout|start)" words.out; then echo "BAD msg-words"; bad=1; else echo "ok msg-words"; fi; }
words <<'E'
http("x")@
math("x")@
Table()@
SecureRandom()@
val x = null
run { echo $x }@
val l = []
run { echo $l }@
val m = [a: 1]
run { echo $m }@
val l = [1, null]
run { echo $l }@
val x = "-n"
run { echo $x }@
val x = ""
run { cat a/${x}/b }@
run { cat }.input(["a\nb"]).run()@
run { cat }.input([[1]]).run()@
run { cat }.input([a: 1]).run()@
run { cat }.input(null).run()@
run { true }.env([1: 2]).run()@
run { true }.env(3).run()@
run { true }.env([A: [1]]).run()@
run { true }.allow("x").run()@
run { true | true }.allow(1).run()@
run { true }.allow([zz: 1]).run()@
run { true }.allow([1, 2]).run()@
run { true }.timeout(-1).run()@
run { true }.cwd(null).run()@
sleep(-1)@
glob(null)@
env.B = [1]@
val f = null
f()@
val g = 5
g()@
fun f(n) = f(n + 1)
f(1)@
fun f(n) = f(n + 1)
try { f(1) } catch (e) { println(e) }@
E

# ${x?}: maybe nothing
t maybe "a b|a b|a p q b|<>|ab/0" <<'E'
val x = null
val l = []
val pq = ["p", "q"]
val e = ""
print(run { echo a ${x?} b } + "|")
print(run { echo a ${l?} b } + "|")
print(run { echo a ${pq?} b } + "|")
print(run { echo "<${e?}>" } + "|")
println(run { echo "a${x?}b" })
E
t maybe-path "ok/0" <<'E'
val x = ""
run { mkdir -p a/b }
run { test -d a/${x?}/b }
println("ok")
E
t maybe-dash "s:2: argument 1 of echo starts with '-' (a value is never an option): echo would take it as one, and prints a '--' too; write printf -- '%s\\n' \$x, or \${x!} to pass it as it is/1" <<'E'
val x = "-n"
run { echo ${x?} }
E
t maybe-bare "s:2: unclear: write \${x?} for 'maybe nothing', or \"\$x\"? for a pattern [E17]/2" <<'E'
val x = "a"
run { echo $x? }
E
t maybe-string-only-run "s:2: \${x?} (nothing when x is null or empty) works in a command, run { … }; in a string write \${x ?: \"\"} [D2]/2" <<'E'
val x = null
println("${x?}")
E
t msg-trailing-null "s:2: element 1 of a list for a command is null/1" <<'E'
val l = ["a", null]
run { cat }.input(l).run()
E
t msg-nested "s:1: element 0 of a list for a command is a list; give strings/1" <<'E'
run { printf "[%s]" ${[["a"], "b"]} }
E
t msg-call-list "s:2: 't' is a list, not a function/1" <<'E'
var t = [1]
fun h() { t() }
h()
E
t maybe-redirect "s:2: \${x?} is for arguments; a redirect target is one file name [E12]/2" <<'E'
val x = "o.txt"
run { echo hi > ${x?} }
E
t maybe-assign "s:2: \${x?} is for arguments; an assignment always has a value [E13]/2" <<'E'
val x = "v"
run { A=${x?} true }
E
# a thrown string is the script's own text, at both levels: never read as a Lua error
for u in "" 3; do printf 'throw "stack overflow"\n' > th.dsh; got=$(DSH_UNTRUSTED=$u timeout 15 "$D" th.dsh </dev/null 2>&1 | sed 's,[^ ]*th\.dsh:,th:,')
  if [ "$got" = "th:1: stack overflow" ]; then echo "ok msg-thrown-kept$u"; else echo "BAD msg-thrown-kept$u: got '$got'"; bad=1; fi; done

# arity of declared funs and data classes
t arity-few "s:2: no argument for 'b': fun f(a, b) [D8]/2" <<'E'
fun f(a, b) = a
println(f(1))
E
t arity-many "s:2: too many arguments: fun f(a) [D8]/2" <<'E'
fun f(a) = a
println(f(1, 2))
E
t arity-data "s:2: no argument for 'a': data class P(a, b = …) [D8]/2" <<'E'
data class P(val a, val b = 0)
println(P())
E
t arity-hoisted "s:1: too many arguments: fun g(n) [D8]/2" <<'E'
println(g(1, 2))
fun g(n) = n
E
t arity-trail "s:2: no argument for 'a': fun g(a, h); a trailing lambda gives the last parameter [D8]/2" <<'E'
fun g(a, h) = h(a)
println(g { it + 1 })
E
t arity-ok "11 3 30 P(a=1, b=0)/0" <<'E'
fun f(a, b = 1) = a + b
data class P(val a, val b = 0)
fun g(a, b = 2, h) = h(a + b)
println(f(1) + f(1, 5) + f(b = 2, a = 1), g(0) { it + 1 }, g(1) { x -> x * 10 }, P(1))
E
t arity-value-unchecked "null/0" <<'E'
fun f(a, b) = b
val g = f
println(g(1))
E

# integer overflow is an error
OV="integer overflow: the result of"
OVT="does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()"
t ov-add "s:2: $OV '+' $OVT/1" <<'E'
val a = 9223372036854775807
println(a + 1)
E
t ov-literals "s:1: $OV '+' $OVT/1" <<'E'
println(9223372036854775807 + 1)
E
t ov-sub "s:2: $OV '-' $OVT/1" <<'E'
val m = -9223372036854775807 - 1
println(m - 1)
E
t ov-neg "s:2: $OV '-' $OVT/1" <<'E'
val m = -9223372036854775807 - 1
println(-m)
E
t ov-div "s:2: $OV '/' $OVT/1" <<'E'
val m = -9223372036854775807 - 1
println(m / -1)
E
t ov-mul "2432902008176640000 s:1: $OV '*' $OVT/1" <<'E'
fun fact(n) = if (n < 2) 1 else n * fact(n - 1)
println(fact(20))
println(fact(21))
E
t ov-inc "s:2: $OV '+' $OVT/1" <<'E'
val l = [9223372036854775807]
l[0]++
E
t ov-sum "s:1: integer overflow: the exact sum does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }/1" <<'E'
println([9223372036854775807, 1].sum())
E
# a Double against an exact
# number compares exact values (==, keys, distinct, sorting agree); exact text reads back; NaN sorts last and min/max
# give it; %e/%g of an exact number are half up on its value; -0.0 survives text and JSON; the least Int is a literal;
# a Double key against a text key is the twin error for [] and in alike; '%' refuses a fraction beside a Double; a
# Double's text is the shortest that reads back; a whole Double is an index everywhere; precision past 100 is refused
t numbers-exact-compare "true false false null 2 2 [9007199254740992.0, 9007199254740992, 9007199254740993, 9007199254740995] false true true true true 0.000000000931322574615478515625 true true 1 10 0 10 0 '1e-1000000' is not a number that fits exactly in 64 bits; for an approximate value s.toDouble() [1, 2, 3, NaN] NaN NaN NaN NaN NaN [NaN, 3, 1] 1.3 1.3e+00 1.3 9007199254740993 3.333333e-01 1E-10 3.e+01 100000 1e+06 format: the precision 101 is more than 100 places 102 -Infinity -Infinity -Infinity -Infinity -4611686018427387904 true -4611686018427387903 the map has the key \"1\" (text), not 1 (a number); look it up as k.toString() the map has the key \"1\" (text), not 1 (a number); look it up as k.toString() '%' takes integers (it is Kotlin's rem), not 1.5; '/' is exact in dialectsh script: if that came from a division, write a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b) '%' takes integers (it is Kotlin's rem), not 0.5; '/' is exact in dialectsh script: if that came from a division, write a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b) 1.0 5.960464477539063e-08 true 5.960464477539063e-08 0.00000005960464477539 17 17 null [1, 2] -4611686018427387904 -4,611,686,018,427,387,904 the range 0..67108864 has 67108865 elements, too many to make a list; loop over it with for/0" <<'E'
fun probe(f) = try { f() } catch (e) { e.message }
val a = 9007199254740992
val b = a + 1
val d = b.toDouble()
println(a == d, b == d, a == b, [(b): "invoice"][d], [b, d, a].distinct().size, [d, b, a].distinct().size, [b, d, a, b + 2].sorted())
println(0.1.toDouble() == 0.1, 0.5.toDouble() == 1 / 2, (1 / 3).toDouble() < 1 / 3, 1e300.toDouble() > 4611686018427387903, -0.0.toDouble() == 0)
val x = 1 / 1073741824
println(x, x.toString().toRational() === x, 0.000000000931322574615478515625 === x, "10000000000000000000/10000000000000000000".toRational())
println("1e+000001".toRational(), "0e1000000".toRational(), 1e+000001, 0e1000000, probe { "1e-1000000".toRational() })
val n = 0.toDouble() / 0
println([2, n, 1, 3].sorted(), min(1, n), min(n, 1), max(n, 1), [2, n, 1].min(), [2, n, 1].max(), [3, n, 1].sortedDescending())
println("%.1f %.1e %.2g %.16g %e %G %#.0e %g %g".format(1.25, 1.25, 1.25, 9007199254740993, 1 / 3, 1 / 10000000000, 25, 100000, 1000000))
println(probe { "%.101f".format(1 / 3) }, "%.100f".format(1 / 3).length)
val z = -0.toDouble()
println(1 / z.toString().toDouble(), 1 / z.toJson().parseJson(), 1 / "-0".toDouble(), 1 / "[-0.0]".parseJson()[0])
println(-4611686018427387904, -4611686018427387904 is Int, -4611686018427387904 + 1)
val m = ["1": 5]
val k = 1.toDouble()
println(probe { m[k] }, probe { k in m })
println(probe { 1.5 % 1.toDouble() }, probe { 1.toDouble() % (1 / 2) }, 7.toDouble() % 2)
val t = pow(2, -24).toDouble()
println(t, "5.960464477539063e-08".toDouble() == t, t.toJson(), "%.20f".format(t))
println([17][0.toDouble()], [17].getOrNull(0.toDouble()), [17].getOrNull(1.toDouble()), [1, 2, 3].subList(0.toDouble(), 2.toDouble()))
val y = "-4611686018427387904".toInt().toDouble()
println("%d".format(y), "%,d".format(y))
println(probe { (0..67108864).toList() })
E
# sum, sumOf and average add in wide numbers: only the result must fit
t sum-wide "3000000000000000000 3000000000000000000 9223372036854775807 0.5 3000000000000000000 1.3333333333333333 s:6: number overflow: the exact average does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }/1" <<'E'
val n = 3000000000000000000
println([n, n].average(), [n, n, -n].sum(), [9223372036854775807, 9223372036854775807, -9223372036854775807].sum())
println([1 / 9223372036854775807, 1 / 2, -1 / 9223372036854775807].sum())
println([n, n, -n].sumOf { it })
println([1, 1.toDouble(), 2].average())
println([1 / 9223372036854775807, 1 / 9223372036854775806].average())
E
t ov-toint "s:1: toInt: 1e+30 does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); keep it as text, or x.toDouble()/1" <<'E'
println(1.0e30.toDouble().toInt())
E
t ov-literal "s:1: the integer 9223372036854775808 does not fit in dialectsh's integers (64 bits, the largest is 9223372036854775807); for an approximate value write a Double: 9223372036854775808.0.toDouble() [D2]/2" <<'E'
println(9223372036854775808)
E
t ov-literal-exact "s:1: the number 1e300 has no exact value that fits in 64 bits; for an approximate value write 1e300.toDouble() [D2]/2" <<'E'
println(1e300)
E
t ov-edges "4611686018427387903 -4611686018427387903 -9223372036854775808 9223372036854775807 -4611686018427387904 -7/3 0 5 1e+20 1/1537228672809129301 -9223372036854775808 4611686018427387904 -9223372036854775808 -4611686018427387904/3 number overflow: the exact result of 1/1537228672809129301 * 1/7 is too large to keep exactly (dialectsh keeps a numerator and a denominator of 64 bits each); convert one operand first: x.toDouble() (approximate), or round: x.decimal(n)/0" <<'E'
println(2147483647 * 2147483649, -2147483647 * 2147483649, -9223372036854775807 - 1, 0x7fffffffffffffff, (-9223372036854775807 - 1) / 2, (7 / -3).toString(), 3 + -3, 2.5 * 2, 1.0e20.toDouble() + -1)
val tiny = 3 / 4611686018427387903
println(tiny.toString(), -9223372036854775808, 4611686018427387903 + 1, -(4611686018427387903 + 1) * 2, ((-9223372036854775807 - 1) / 6).toString())
try { println(tiny * (1 / 7)) } catch (e) { println(e.message) }
E
# the Int edges (-2^63, 2^62, 2^63 - 1) through SQL, JSON, map keys, distinct, sorting, command words and ranges; a
# wide Rational is one value as a key
t int64-edges "true true 4611686018427387904 9223372036854775807 9223372036854775807 [-9223372036854775808, 4611686018427387904, 9223372036854775807] true w t m 2 [-9223372036854775808, -0.5, 1/3, 9223372036854775807/9223372036854775806, 4611686018427387904, 9223372036854775807] [9223372036854775807, 1/3, -0.5, -9223372036854775808] 2 x-9223372036854775808 4611686018427387904 [-9223372036854775808, -9223372036854775807, -9223372036854775806] [9223372036854775805, 9223372036854775806, 9223372036854775807] a b 2 true false/0" <<'E'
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
# literals summed at compile time: the bound is exact, so a chain of small ones cannot creep past 2^63 - 1
t int64-literal-chain "s:1: integer overflow: the result of '+' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()/1" <<'E'
println(9223372036854767616 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512)
E
# ranges at the Int bounds: a lazy one stops at its last (x + step would wrap), a progression stepped again keeps its last
t int64-range-ends "[9223372036854775807] [-9223372036854775807, -9223372036854775808] [] 0 9223372036854775806 -2 -2 [10, 9, 8, 7, 6, 5, 4, 3, 2]/0" <<'E'
val x = 9223372036854775807
val m = -9223372036854775808
println((x..x).asSequence().take(3).toList(), (-9223372036854775807 downTo m).asSequence().take(5).toList(), (1 until m).asSequence().toList())
println(((1 until m step 2) step 1).size, ((m..x step 2) step 1).last, (m..0 step 3).last, ((m..0 step 3) step 2).last, ((10 downTo 1 step 4) step 1).toList())
E
# pow with the exponent -2^63: its magnitude read unsigned, so a power that does not fit is an overflow, not 1
t int64-pow-min "pow(2, -9223372036854775808) is too large to keep exactly; for an approximate value: pow(2.toDouble(), -9223372036854775808) pow(0.5, -9223372036854775808) is too large to keep exactly; for an approximate value: pow(x.toDouble(), -9223372036854775808) 1 1 -1 -9223372036854775808/0" <<'E'
val m = -9223372036854775808
for (f in [{ pow(2, m) }, { pow(0.5, m) }]) { try { println(f()) } catch (e) { println(e.message) } }
println(pow(1, m), pow(-1, m), pow(-1, m + 1), pow(-2, 63))
E
# a negative Double to an odd Int power past 2^53 keeps its sign (the exponent's Double is even)
t pow-double-parity "-1.0 1.0 -8.0 -0.5/0" <<'E'
val m = -9223372036854775808
println(pow(-1.toDouble(), m + 1), pow(-1.toDouble(), m), pow(-2.toDouble(), 3), pow(-2.toDouble(), -1))
E
# abs of the Double -2^63 is the Double 2^63 (only the Int -2^63 has no abs)
t int64-abs-double "9.223372036854776e+18 integer overflow: the result of 'abs' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()/0" <<'E'
val m = -9223372036854775808
println(abs(m.toDouble()))
try { println(abs(m)) } catch (e) { println(e.message) }
E
# -2^63 rounded and formatted: no fraction form is needed, so no overflow
t int64-min-format "-9223372036854775808 -9223372036854775808 -9223372036854775808.00 -9.223372e+18 -9.22337e+18 -9.223E+18/0" <<'E'
val m = -9223372036854775808
println(m.decimal(2), m.decimal(0, "floor"), "%.2f".format(m), "%e".format(m), "%g".format(m), "%.3E".format(m))
E
# a sum or average past 64 bits on the way whose exact result is -2^63: the Int, not an overflow
t int64-min-sum "-9223372036854775808 -9223372036854775808 -9223372036854775808 -9223372036854775808 integer overflow: the exact sum does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }/0" <<'E'
val m = -9223372036854775808
println([m, m].average(), [m, -1, 1].sum(), [-9223372036854775807, -1 / 2, -1 / 2].sum(), [m, -1, 1].asSequence().sum())
try { println([m, -1].sum()) } catch (e) { println(e.message) }
E
# "%,d" takes a whole Double in the Int range, as "%d" does
t int64-grouped-double "4,611,686,018,427,387,904 -9,223,372,036,854,775,808/0" <<'E'
println("%,d".format(4611686018427387904.toDouble()), "%,d".format((-9223372036854775808).toDouble()))
E
# -2^63 written as a decimal or a whole fraction reads as the Int, as -2^63 written plainly does
t int64-min-text "-9223372036854775808 true -9223372036854775808 true true '9223372036854775808.0' is not a number that fits exactly in 64 bits; for an approximate value s.toDouble()/0" <<'E'
val a = "-9223372036854775808.0".toRational()
val b = "-18446744073709551616/2".toRational()
println(a, a is Int, b, b is Int, "-9223372036854775808.0".parseJson() is Int)
try { println("9223372036854775808.0".toRational()) } catch (e) { println(e.message) }
E
# the literal -2^63 with a point or an exponent is the Int, as its text is; without the minus it does not fit
t int64-min-literal-dec "-9223372036854775808 true -9223372036854775808 -9223372036854775808/0" <<'E'
val x: Int = -9223372036854775808.0
println(x, -9223372036854775808e0 is Int, -922337203685477580.8e1, x + 0)
E
t int64-min-literal-dec-pos "s:1: the number 9223372036854775808.0 has no exact value that fits in 64 bits; for an approximate value write 9223372036854775808.0.toDouble() [D2]/2" <<'E'
println(-(9223372036854775808.0))
E
# removeIf / removeAll / retainAll whose predicate throws: the list is as it was (every decision is made before a change)
t removeif-throws "[1, 2, 3] 3 [1, 2, 3, 4] [5, 6, 7] true [1, 3] 134 [1, 2, 4, 5, 7] 200 [64, 65, 128, 129]/0" <<'E'
val xs = [1, 2, 3]
try { xs.removeIf { if (it == 3) throw "stop"
  it == 1 } } catch (e) { println(xs, xs.size) }
val ys = [1, 2, 3, 4]
try { ys.retainAll { if (it == 4) throw "stop"
  it % 2 == 1 } } catch (e) { println(ys) }
val ws = [5, 6, 7]
try { ws.removeAll { if (it == 7) throw "stop"
  it == 5 } } catch (e) { println(ws) }
println(ys.removeIf { it % 2 == 0 }, ys)
val zs = (1..200).toList()
zs.removeIf { it % 3 == 0 }
val vs = (1..130).toList()
vs.retainAll { it == 64 || it == 65 || it == 128 || it == 129 }
println(zs.size, zs.take(5), zs.last(), vs)
E
# counts up to 2^63 - 1 on lists: drop does not wrap its start (it hung), a window past the end is partial, not empty
t int64-list-counts "[] [] [[1, 2, 3], [2, 3], [3]] [] [[1, 2]] [1, 2]/0" <<'E'
val x = 9223372036854775807
println([1, 2].drop(x), [1, 2].asSequence().drop(x).toList(), [1, 2, 3].windowed(x, 1, true), [1, 2, 3].windowed(x), [1, 2, 3].windowed(2, x, true), [1, 2].takeLast(x))
E
# a lazy chunked whose source ends inside the last chunk does not pull it again (a zip read on past its end)
t seq-chunked-end "pulled 1 pulled 2 pulled 3 [[[1, 10], [2, 20]]] [[1, 2], [3, 4], [5]]/0" <<'E'
val s = [1, 2, 3, 4, 5].asSequence().onEach { println("pulled " + it) }.zip([10, 20].asSequence())
println(s.chunked(3).toList(), [1, 2, 3, 4, 5].asSequence().chunked(2).toList())
E
# a stepped byte slice ends at the last index its range reaches, as a list's slice does (0..10 step 3 is 0, 3, 6, 9)
t bytes-slice-step "[97, 100, 103, 106] [97, 100, 103, 106] [106, 102, 98] [98] slice 0..12 step 4 is out of range (size 10)/0" <<'E'
val b = "abcdefghij".toBytes()
println(b.slice(0..10 step 3).toList(), [97, 98, 99, 100, 101, 102, 103, 104, 105, 106].slice(0..10 step 3), b.slice(9 downTo 0 step 4).toList(), b.slice(1..20 step 30).toList())
try { println(b.slice(0..12 step 4)) } catch (e) { println(e.message) }
E

# float text: the shortest that reads back
t float-text "0.3333333333333333 0.30000000000000004 0.1 0.6666666666666666 5.0 1e+20 1e-07 123456789.125 -0.0 Infinity NaN/0" <<'E'
val one = 1.toDouble()
println(one / 3, 0.1.toDouble() + 0.2.toDouble(), 0.1.toDouble(), 2 / 3.toDouble(), 5.toDouble(), 1.0e20.toDouble(), 1.0e-7.toDouble(), 123456789.125.toDouble(), -0.0.toDouble(), 1.0e308.toDouble() * 10, 0.0.toDouble() / 0)
E
t exact-text "0.3 1/3 0.5 -7/6 0.125 2 1/3 7/2/0" <<'E'
println(0.1 + 0.2, (1 / 3).toString(), 1 / 2, (-7 / 6).toString(), 1 / 8, 3 * (2 / 3), (1 / 3).toString(), "${7 / 2}".replace(".5", "/2").replace("3/2", "7/2"))
E
t float-arg "0.3333333333333333|0.1|0.25 s:4: 1/3 has a fraction part, so it is not a command argument (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()/1" <<'E'
val x = 1.toDouble() / 3
val y = 0.1
println(run { echo $x } + "|" + "${y}" + "|" + run { echo ${(1 / 4).toDouble()} })
run { echo ${1 / 3} }
E
t float-json "[0.1,0.3333333333333333,5.0,5,0.25] true false true s:4: toJson: 1/3 has no decimal form; round it: x.decimal(n), or x.toDouble()/1" <<'E'
val j = [0.1, 1.toDouble() / 3, 5.toDouble(), 5, 1 / 4].toJson()
val b = j.parseJson()
println(j, b[2] == 5, b[1] == 1.toDouble() / 3, b[4] is Rational)
println([1 / 3].toJson())
E

# member access
t member-props "2 [a, b] [1, 2] 1 null 5/0" <<'E'
val m = [a: 1, b: 2]
val n = [size: 5]
println(m.size, m.keys, m.values, m.a, m.nope, n["size"])
E
t member-both "s:2: 'size' is both a key of this map and its count: write m[\"size\"] for the key, m.entries.size for the count/1" <<'E'
val m = [size: 9]
println(m.size)
E
t member-method-as-prop "s:2: 'isEmpty' is a method of maps: write m.isEmpty(…)/1" <<'E'
val m = [a: 1]
println(m.isEmpty)
E
t member-prop-as-method "s:2: 'size' is a property of maps: write m.size/1" <<'E'
val m = [a: 1]
println(m.size())
E
t member-set "s:2: 'size' is a member of maps, not a key: write m[\"size\"] = … for the key/1" <<'E'
val m = [a: 1]
m.size = 3
E
t member-key-method "s:2: 'filter' is a method of maps: write m.filter(…); for the key write m[\"filter\"]/1" <<'E'
val m = [filter: 1]
println(m.filter)
E
t member-sql "2 1 s:3: 'size' on a map read from data could be its field or its count: write m[\"size\"] for the field (null when missing), m.count() for the count/1" <<'E'
val r = sql { select 1 as size, 2 as path }
println(r[0].path, r[0]["size"])
println(r[0].size)
E
t member-record "3 a F(name=a, size=4) s:4: F has no property 'keys'/1" <<'E'
data class F(val name, val size)
val f = F("a", 3)
println(f.size, f.name, f.copy(size = 4))
println(f.keys)
E
t member-record-set "s:3: F has no property 'nope'/1" <<'E'
data class F(val name)
val f = F("a")
f.nope = 1
E
t member-list-hint "s:1: a list has no method 'size'; it is a property: write .size [D22]/2" <<'E'
println([1].size())
E
t member-list-prop-hint "s:2: a list has no property 'isEmpty'; it is a method: write .isEmpty()/1" <<'E'
val l = [1]
println(l.isEmpty)
E

# closed data classes, identity by declaration
t data-var "P(x=1, y=6) true P(x=2, y=6)/0" <<'E'
data class P(val x, var y = 0)
val p = P(1)
p.y = 5
p.y += 1
println(p, p == P(1, 6), p.copy(x = 2))
E
t data-val "s:3: P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …)/1" <<'E'
data class P(val x)
val p = P(1)
p.x = 3
E
t data-by-decl "false true true false true/0" <<'E'
fun a() { data class P(val x)
return P(1) }
fun b() { data class P(val x)
return P(1) }
data class Q(val x)
println(a() == b(), a() == a(), [a()].contains(a()), Q(1) == [x: 1], Q(1).copy() == Q(1))
E

# hoisting: bodies of top-level functions see every top-level name; a block's functions know each other
t hoist-later-val "1/0" <<'E'
fun f() = y
val y = 1
println(f())
E
t hoist-later-val-early "s:1: 'f' is called before line 2 has run: it uses 'x', which gets its value there/1" <<'E'
println(f())
val x = 2
fun f() = x
E
t hoist-through "5/0" <<'E'
fun g() { val q = h(); return q }
fun h() = w
val w = 5
println(g())
E
t hoist-top-code-still-ordered "s:1: unknown name 'z' [D5]/2" <<'E'
println(z)
val z = 1
E
t local-mutual "a/0" <<'E'
fun outer() {
  fun a(n) = if (n == 0) "a" else b(n - 1)
  fun b(n) = a(n)
  return a(3)
}
println(outer())
E
t local-before "s:2: 'a' is used before its definition on line 3; a function in a block exists from its definition on (the functions of a block may call each other) [D26]/2" <<'E'
fun outer() {
  println(a())
  fun a() = 1
}
outer()
E
t local-shadow-before "s:2: 'f' is used before its definition on line 3; a function in a block exists from its definition on (the functions of a block may call each other) [D26]/2" <<'E'
fun f() = 1
fun g() { println(f())
  fun f() = 2 }
g()
E
t local-stub "s:2: 'b' is called before its definition on line 4 has run/1" <<'E'
fun outer() {
  fun a() = b()
  println(a())
  fun b() = 1
}
outer()
E
t local-data-mutual "P(x=Q(y=1))/0" <<'E'
fun outer() {
  fun mk() = P(Q(1))
  data class Q(val y)
  data class P(val x)
  return mk()
}
println(outer())
E
t local-stub-value "1 1 true/0" <<'E'
fun outer() {
  fun a() = b
  val h = a()
  fun b() = 1
  println(b(), h(), h === b)
}
outer()
E
t local-default-later "1/0" <<'E'
fun outer() {
  fun a(x = b()) = x
  fun b() = 1
  return a()
}
println(outer())
E
t hoist-prelude-shadow "s:3: 'println' is used as the prelude's println in a function above (line 1); a top-level val of that name would take its place there: choose another name [D3]/2" <<'E'
fun f() { println("hi") }
f()
val println = 3
E
t hoist-prelude-plain "a/0" <<'E'
println("a")
val println = 3
E
t hoist-error-order "s:1: unknown name 'nosuch1' [D5]/2" <<'E'
fun f() = nosuch1
println(nosuch2)
E
t hoist-later-var "3/0" <<'E'
fun g() { y = 3 }
var y = 1
g()
println(y)
E
t hoist-later-destr "6/0" <<'E'
val (a, b) = [1, 2]
fun s() = a + b + c
val c = 3
println(s())
E

# strings count characters
t str-chars "11 13 é éll 6 dlröw olléh ··héllo wörld [é  ]/0" <<'E'
val s = "héllo wörld"
println(s.length, s.byteLength, s[1], s.substring(1, 4), s.indexOf("w"), s.reversed(), s.padStart(13, "·"), "[" + "é".padEnd(3) + "]")
E
t str-for "[a, é, €, 😀] 4 [240, 159, 152, 128]/0" <<'E'
val o = []
for (c in "aé€😀") o.add(c)
println(o, "aé€😀".length, "😀".bytes())
E
t str-invalid "4 4 [97, 162, 194, 98] [162] [97, 162] true/0" <<'E'
val bad = run { printf 'a\242\302b' }
var back = ""
for (c in bad) back += c
println(bad.length, bad.byteLength, bad.bytes(), bad[1].bytes(), bad.substring(0, 2).bytes(), back == bad)
E
t str-reversed-invalid "s:2: reversed() needs valid UTF-8: byte 1 is not part of a character/1" <<'E'
val bad = run { printf 'a\242\302b' }
println(bad.reversed())
E
t str-truncated "1 2 [195]/0" <<'E'
val half = run { printf '\303' }
println(half.length, (half + run { printf '\251' }).byteLength, half.bytes())
E
t str-overlong "2/0" <<'E'
println(run { printf '\300\257' }.length)
E
t str-pad-one "s:1: padStart pads with one character, not 2/1" <<'E'
println("a".padStart(3, "xy"))
E
t str-regex-pos "4 5 x [1, 2, 6] 6 a<éé>b<é>/0" <<'E'
val s = "héé x é"
val m = re { x }.find(s)
println(m.start, m.end, s.substring(m.start, m.end), re { é }.findAll(s).map { it.start }, re { é }.find(s, 3).start, re { é+ }.replace("aéébé") { "<" + it.value + ">" })
E
t str-long-loop "4000/0" <<'E'
val u = "abcdéfghij".repeat(4000)
var n = 0
for (i in 0 until u.length) { if (u[i] == "é") n++ }
println(n)
E

# strings: indexing, substring, indexOf against the walk of for (c in s), on random long strings with stray bytes
t str-property "bad 0/0" <<'E'
val raw = run { printf 'a é € 😀 \303 \251 \242 \355\240\200 \360\237 \364\220\200\200 z' }.split(" ")
var seed = 7
fun rnd(n) { seed = (seed * 1103515245 + 12345) % 2147483648
  return seed % n }
var bad = 0
for (t in 0 until 300) {
  var s = ""
  val k = rnd(120)
  for (j in 0 until k) s += raw[rnd(raw.size)]
  val cs = []
  for (c in s) cs.add(c)
  if (cs.size != s.length || cs.joinToString("") != s) bad++
  for (q in 0 until 6) {
    if (cs.size > 0) {
      val i = rnd(cs.size)
      if (s[i] != cs[i]) bad++
      val a = rnd(cs.size)
      val b = a + rnd(cs.size - a + 1)
      if (s.substring(a, b) != cs.drop(a).take(b - a).joinToString("")) bad++
      val first = cs.indexOf(cs[i])
      val got = s.indexOf(cs[i])
      if (got != first) bad++
    }
  }
}
println("bad", bad)
E
t str-empty-match-step "3 [0, 1, 2, 3]/0" <<'E'
val bad = run { printf '\303ab' }
println(bad.length, re { x* }.findAll(bad).map { it.start })
E
t str-part-of-char "-1 false false/0" <<'E'
val half = run { printf '\251' }
println("é".indexOf(half), "é".contains(half), half in "é")
E
t str-no-backslash-C "s:1: re: \\C (one byte) is not allowed; positions count characters/1" <<'E'
println(re { \C }.find("é"))
E
t str-index-length "s:1: index 1 is out of range (length 1)/1" <<'E'
println("é"[1])
E

# return, break, continue through try
t try-jumps "fin 1 fin 2 one caught 2 i 0 f0 f1 i 2 f2 f3 inner 7 0 2 out r0/0" <<'E'
fun f(x) {
  try {
    if (x == 1) return "one"
    val y = x / 0
    return "no"
  } catch (e) {
    return "caught " + x
  } finally {
    println("fin " + x)
  }
}
println(f(1), f(2))
fun g(): Int {
  for (i in 0..5) {
    try {
      if (i == 1) continue
      if (i == 3) break
      println("i " + i)
    } finally { println("f" + i) }
  }
  try { try { return 7 } finally { println("inner") } } catch (e) { }
  return 0
}
println(g())
for (k in 0..2) { try { try { if (k == 1) continue; println(k) } catch (e) { } } catch (e) { } }
fun h() { while (true) { try { try { break } catch (e) { } } catch (e) { } }; return "out" }
println(h())
fun nested() { for (i in 0..1) { try { for (j in 0..3) { try { if (j == 1) break } catch (e) {} } ; return "r" + i } catch (e) {} }; return "end" }
println(nested())
E
t try-finally-return "s:2: no return inside a finally [D17]/2" <<'E'
fun f() {
  try { } finally { return 1 }
}
E
t try-finally-break "s:2: 'break' outside a loop (a finally is in between) [D16]/2" <<'E'
for (i in 0..1) {
  try { } finally { break }
}
E
t try-top-return "s:2: no return at the top level; use exit(n) [D17]/2" <<'E'
try {
  return 1
} catch (e) { }
E
t try-return-lines "s:3: division by zero/1" <<'E'
fun f() {
  try {
    val x = 1 / 0
    return x
  } finally {
  }
}
f()
E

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
t sealed-class-hint "s:1: dialectsh script has no 'sealed class': its only classes are data classes (data class P(val x: Int)); for variants give one a field naming its kind and branch with when [D2]/2" <<'E'
sealed class X
E
t error-not-string "s:1: Error has no method 'contains'; an Error is not a string: write e.message.contains(…)/1" <<'E'
try { 1 / 0 } catch (e) { println(e.contains("zero")) }
E

# is, typed catch
t is-kinds "Int Rational Double String Boolean List Map Range Function P other  true false true false true true false true P 5 Error division by zero cmd 1 outer plain/0" <<'E'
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
t is-unknown "s:1: 'Foo' is not a kind; is takes String, Int, Rational, Double, Number, Boolean, List, Map, Range, Function, Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response, Bytes, Sequence, File, Table, TableStream, Row, Any or a data class [D5]/2" <<'E'
println(1 is Foo)
E
t is-generic "s:1: is checks the kind only: write is List [D2]/2" <<'E'
println(1 is List<Int>)
E
t catch-unreached "s:1: this catch is never reached: the catch above it has no kind and takes every error [D27]/2" <<'E'
try { } catch (e) { } catch (e: Error) { }
E
t is-local-class "true false/0" <<'E'
fun f() { data class L(val a)
return L(1) }
data class L(val a)
println(f() is Any, f() is L)
E

# Interactions between expression forms, control flow and existing operations.
t record-index "P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …) P has no property 'extra' P has no property 'zz' 1 an Error cannot be changed; throw a new value instead/0" <<'E'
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
t is-local-before "s:3: 'Q' is used before its definition on line 4; a class in a block exists from its definition on [D26]/2" <<'E'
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
t is-later-val-body "s:2: 'Int' is used as a kind above (line 1); a top-level val of that name would take its place there: choose another name [D3]/2" <<'E'
fun g() = 1 is Int
val Int = 2
E
t is-shadowed-kind "s:2: 'Int' is a val here, not the kind Int; choose another name for it [D5]/2" <<'E'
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
t return-in-value-if "s:3: no return inside an if used as a value; write it as a statement whose branches return, or give null and test it: val x = (if (…) … else null) ?: return [D17]/2" <<'E'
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
t fast-path-errors "9223372036854775807 $OV '+' $OVT $OV '-' $OVT a1 3.5 3.5 -1 '-' needs numbers, not a string '<' compares two numbers or two strings, not null and an integer true false true '<' compares two numbers or two strings, not a string and an integer/0" <<'E'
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
t fence-early "s:1: the sh {{ … }} ended here, at the first }}, and another follows on this line; the text holds }}: write {{{ … }}} (one brace more than the text has in a row) [D1]/2" <<'E'
sh {{ echo "${HOME}}" }}
E
t fence-unfinished "s:1: unfinished sh {{{ … }}} [D1]/2" <<'E'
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
# a function without parameters has one of its own, unused, for call traces (lib/fe_dsh.lua FN.hide)
"$D" --dialect lua -c 'print("fun big() {")
for i = 0, 209 do print("  val v"..i.." = "..i) end
print("  return v0 }")
print("println(big())")' | t many-names-function "s:201: too many names in one function (more than 200); split it into smaller functions/2"

# task options by name, checked when compiled
t task-opt-typo "s:1: task has no option 'dpes'; its options are deps, inputs, outputs, desc [D8]/2" <<'E'
task("b", dpes = ["a"]) { }
E
t task-opt-map "s:1: task takes 1 argument and its options by name: task(\"name\", deps = [\"a\"]) { … } [D8]/2" <<'E'
task("b", [deps: ["a"]]) { }
E
t test-opt "s:1: test has no option 'desc'; it takes none [D8]/2" <<'E'
test("x", desc = "y") { }
E

# a value where SQLite needs a name
t sql-name-from "s:2: a value here stands where SQLite needs a name (a table, column or alias); values are bound, never pasted into the SQL: write the name in the block [S5]/2" <<'E'
val t = "x"
println(sql { select * from $t })
E
t sql-name-order "s:2: a value here stands where SQLite needs a name (a table, column or alias; ordering by a bound value orders by a constant); values are bound, never pasted into the SQL: write the name in the block [S5]/2" <<'E'
val c = "a"
println(sql { select 2 as a order by ${c} })
E
t sql-values-ok "[[a: 2, b: 3, c: qx]]/0" <<'E'
val n = 2
val s = "q"
println(sql { select $n as a, ${n + 1} as b, $s || 'x' as c where $n > 1 limit $n })
E

# small prelude gaps
t prelude-gaps-r "0369 54321 1062 0 until 10 step 3 4 0 9 true false [0, 3, 6, 9] 5 0 [] [0, 6, 12, 18] 10 true true false 0:3 1:2 2:1  step needs a positive integer, not 0 step follows a range (a..b step k), not an integer 4 downTo 1 step 2/0" <<'E'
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
t prelude-gaps-m2 "2 2.5 1 5 1.5 1024 1.4142135623730951 -1 1/3 pow(2, 64) is too large to keep exactly; for an approximate value: pow(2.toDouble(), 64) $OV 'abs' $OVT pow of an exact number needs an integer exponent, not 0.5; for a root write pow(x.toDouble(), 0.5) 3 1 bb 6 4 100 max of an empty list; check isEmpty() first true null an env cannot be indexed min takes two numbers; for a list write xs.min()/0" <<'E'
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
t e15-printf "s:1: '\\' before 'n'; write \\\\ for a backslash or use single quotes: printf '…\\n' passes \\n to printf as typed (in \"…\" dialectsh would read it as a line end, sh as a backslash and n) [E15]/2" <<'E'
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
t r7-5_selector "false, true null, null s:3: minBy { }: the selector gave null, and a key is a number, a string or a list of them; give a key for every element (it.x ?: 0), or filter first/1" <<'E'
println([1, 2].joinToString(", ") { it > 1 })
println([1, 2].joinToString(", ") { null })
println([1, 5, 7].minBy { if (it == 1) null else it })
println([5, 3, 4].minBy { false })
E
t r7-7_fence "hi/0" <<'E'
if (true) { if (true) { sh {{ echo hi }} }}
E
t r7-8_leak "take needs a count (an integer, 0 or more), not a drop needs a count (an integer, 0 or more), not null format: value 1 is a string; %d needs a number: convert it first (x.toInt(), x.toRational(), x.toDouble())/0" <<'E'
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
t try-value-return "s:1: no return inside a try used as a value; write a statement try that assigns a var, or returns, in its bodies [D17]/2" <<'E'
fun f() { val x = try { return 1 } catch (e) { 2 }
return x }
E
t try-value-decl "s:1: a branch of a try used as a value ends in a declaration; its value would be null [D25]/2" <<'E'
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

# Kotlin's list/map/string functions that real scripts reach for, let, repeat; hints for Kotlin names
t kotlin-batch "[1: [1, 3], 0: [2]] [a: 1, bb: 2] [1: a, 2: bb] 16 6 [1, 2, 3] [1, 10, 2, 20] [[1, a], [2, b]] true true [[2, 4], [1, 3]] [[1, 2], [3]] [3, 2, 1] [bb, cc, a] [1, 3] [1, 3] 0 until 2 [0, 1] 0 1 [a: 10, b: 20] a b.c a.b c abc 6 xy 1 null [2, 4] [1, 3] 1x 2y  reduce of an empty list; use fold(start) { … } flatMap needs lists, not an integer/0" <<'E'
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
t hint-listof "s:1: unknown name 'listOf'; a list is written [1, 2] (or [] when empty), and can always be changed [D5]/2" <<'E'
println(listOf(1))
E
t hint-to "s:1: dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b] [D12]/2" <<'E'
val m = mapOf("a" to 1)
E

# D28: a lambda's last try with one body that gives a value and one that gives none; not for consumers that drop the value
t d28-mixed "s:2: this lambda ends in a try where the try gives a value and the catch gives none, so the lambda's value would be a quiet null when it fails; end the catch with a value (null if that is meant) [D28]/2" <<'E'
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
t elvis-jump-value "s:1: 'return' as a value only after ?: that gives a val, a var or a name its value: val x = a ?: return [D2]/2" <<'E'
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
t d28-if-catch "s:1: this lambda ends in a try where the try gives a value and the catch gives none, so the lambda's value would be a quiet null when it fails; end the catch with a value (null if that is meant) [D28]/2" <<'E'
val r = ["1", "x"].map { try { it.toInt() } catch (e) { if (true) println("bad") } }
E
t r9-collections "true [0, 1, 0, 1, 2] [1, 2, 3] 7 none needs a function { … }/0" <<'E'
println([1, 2].none { it > 5 }, [1, 2].flatMap { 0..it }, [[1], 2..3].flatten())
println([a: null].getOrElse("a") { 7 })
try { println([1,2].none(5)) } catch (e) { println(e.message) }
E

# more Kotlin: entries, coerce*, string toList/first/last/ifEmpty, isNullOrEmpty on null, windowed, takeLast…; no sets (hint)
t kotlin-batch2 "[b] [[key: a, value: 1], [key: b, value: 2]] 3 0 4 1 [a, b, c] a c dflt b x true true false true [[1, 2, 3], [2, 3, 4], [3, 4, 5]] [[1, 2], [3, 4]] [2, 3] [1, 2] null [2, 3] [ab, b] 2.5 null 1 bbb null [0] [1] [a, b, c] a list has no method 'toSet'; dialectsh script has no sets: distinct() drops repeats, and a map's keys are a set 1 2/0" <<'E'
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
t kt-modifier "s:1: dialectsh script has no 'private': write the declaration without it [D2]/2" <<'E'
private fun f() = 1
E
t kt-label "s:2: dialectsh script has no labels: break and continue act on the innermost loop; for an outer one move the loops into a function and return [D2]/2" <<'E'
for (i in 0..2) {
  loop@ while (true) { break }
}
E
t kt-run-scope "s:2: 'println(' is not a command: commands take no '('. dialectsh script goes outside run { } (which is not Kotlin's scope function); at the prompt, start it with ':' [E14]/2" <<'E'
val x = null
x?.let { println(it) } ?: run { println("none") }
E
t kt-generic-call "s:1: unknown name 'mutableMapOf'; a map is written [a: 1, \"b c\": 2] (or [:] when empty), and can always be changed [D5]/2" <<'E'
val m = mutableMapOf<String, Int>()
E
t kt-vararg "s:1: dialectsh script has no vararg: take a list, and call f([a, b]) [D2]/2" <<'E'
fun f(vararg xs) = xs.size
E
t kt-extension "s:1: dialectsh script has no extension functions: write fun name(s: String, …) and call name(x, …) [D2]/2" <<'E'
fun String.shout() = this.uppercase()
E
t kt-enum "s:1: dialectsh script has no enum classes: use strings, or a map from names to values [D2]/2" <<'E'
enum class Color { RED, GREEN }
E
t also "[1, 2] 2/0" <<'E'
val n = [1, 2].also { println(it) }.size
println(n)
E
# Groovy words: def, calls without parentheses, collect/findAll/…, <<, ..<, as, typed declarations
t gv-def "s:1: dialectsh script has no 'def': write val (var when it changes) [D2]/2" <<'E'
def x = 1
E
t gv-noparen "s:1: a call needs parentheses: println(…) [D12]/2" <<'E'
[1, 2].each { println it }
E
t gv-collect "s:2: a list has no method 'findAll'; dialectsh script says filter { }/1" <<'E'
val r = [1, 2]
println(r.findAll { it > 1 })
E
t gv-shift "s:2: dialectsh script has no '<<': l.add(x) appends to a list; there are no bit operators [D2]/2" <<'E'
val l = [1]
l << 2
E
t gv-as "s:1: dialectsh script has no 'as': x.toInt(), x.toDouble() or x.toString() convert, and 'is' tests [D2]/2" <<'E'
println("5" as Integer)
E
t gv-int "s:1: a declaration is val x: Int = … (or var) [D2]/2" <<'E'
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
t r11-as "s:2: dialectsh script has no 'as': x.toInt(), x.toDouble() or x.toString() convert, and 'is' tests [D2]/2" <<'E'
val y = "5"
val x = y as String
E
t r11-e14-arg "s:2: unexpected '('; quote it [E14]/2" <<'E'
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
t jq-input-hint "s:1: a list has no method 'input'; .input(…) feeds commands: jq takes its input as jq(value) { … }, awk as awk(files) { … } or a command's .input [D22]/2" <<'E'
val names = jq { .a }.input("{}")
E

# Kotlin's add(i, x) inserts (it appended x's index and dropped x); remove/removeAll/retainAll/removeIf/slice/plus/minus; joinToString prefix/postfix; toSortedMap
t list-edit "[5, 1, 2, 9, 7] true [5, 1, 2, 9, 7] [5, 8, 1, 2, 9, 7] true false [5, 8, 1, 2, 9, 7] true [5, 1, 2] true [5, 1, 2] true [1, 3] [1, 2] [3, 1] [1, 2, 3] [2, 1] [2] [1, 2] <1>-<2> 1 [a: 1, b: 2] [1, 1] add: index 9 is out of range (0 to 3)/0" <<'E'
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
# a method given more arguments than it takes is an error, not a quiet drop (both levels read the numbers from the runtime's definitions)
t method-arity "contains takes one argument, not 2 map takes one argument, not 2 get takes one argument, not 2 take takes one argument, not 2 repeat takes one argument, not 2/0" <<'E'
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
t prelude-arity "s:1: pow takes 2 arguments, not 3 [D8]/2" <<'E'
println(pow(2, 3, 4))
E
t cond-list-cmp "-1 1 0 s:2: a condition needs a Boolean, not a list; test it: x.isEmpty()/1" <<'E'
println("a".compareTo("b"), "b".compareTo("a"), "a".compareTo("a"))
if ([]) println(1)
E
# a command block's methods with too many arguments: E22 when compiled
t chain-arity "s:1: '.input()' takes one argument, not 2 [E22]/2" <<'E'
println(run { cat }.input("a", "b").text())
E
t object-arity "matches takes one argument, not 2 wait takes no arguments, not 1/0" <<'E'
try { println(re { a }.matches("a", 2)) } catch (e) { println(e.message) }
val j = run { sleep 0 }.start()
try { j.wait(1) } catch (e) { println(e.message) }
j.wait()
E

# a first-time user's surprises: Match record, assert { msg }, strict toInt, toJson args, regex replace/contains/matches on strings, roundToInt, getOrPut, associate, list sort keys
t newuser "12-34 [12-34, 12, 34] 5 Match(value=12-34, start=5, end=10, groups=[12-34, 12, 34]) Match has no property 'groupValues'; a match has value, start, end and groups (groups[0] the whole match, groups[1] the first group) assertion failed: expected 5 42 42 +7 7  42  null 0x1F null 1e3 null 3.0 null 1000.0 1.5 null ' 42 ' is not an integer; trim() it first '3.0' is not an integer; toDouble().toInt() takes a decimal toJson takes no arguments, not 1; for indented JSON: x.toJson(indent = 2) 1a 2b true true 3 -2 7 true 1 1 [k: 1] [a: 1, bb: 2] [z, x, y]/0" <<'E'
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
t py-len "s:1: unknown name 'len'; write xs.size for a list or map, s.length for a string [D5]/2" <<'E'
println(len([1, 2]))
E
t py-slice "s:2: a part of a list is xs.subList(a, b) or xs.slice(a until b); of a string, s.substring(a, b) [D2]/2" <<'E'
val l = [1, 2, 3]
println(l[1:2])
E
t py-and "s:1: write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators [D2]/2" <<'E'
println(true and false)
E
t py-comprehension "s:1: a list from a list is xs.map { … } (or filter { … }); for is a statement [D2]/2" <<'E'
println([x * 2 for x in [1, 2]])
E
t py-append "s:2: a list has no method 'append'; dialectsh script says add(x)/1" <<'E'
val l = [1]
l.append(2)
E
# a data analyst's surprises: format pads by characters; %d with a fraction; pow overflow names pow; IN with a list; return in a value if
t analyst "Zoë   |    é|ëé| Zoë   |   2.3|3   | format: value 1 (2.5) is not a whole number, and %d needs one ('/' is exact in dialectsh script): for integer division write a.floorDiv(b), or round: x.roundToInt(), or %.0f pow(10, 19) is too large to keep exactly; for an approximate value: pow(10.toDouble(), 19) 1024 1.4142135623730951 [[id: 1]] [[id: 1]]/0" <<'E'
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
# onExit: last registered first, also from a function; e.status and e.signal; a failing block is told after the script's own failure, and the next one runs; exit() and onExit inside onExit are refused
t onexit "true from a function second cleaned 0 null/0" <<'E'
val tmp = run { mktemp -d }
onExit { e -> run { rm -rf $tmp }; println("cleaned", e.status, e.signal) }
onExit { println("second") }
fun helper() { onExit { println("from a function") } }
helper()
println(run { test -d $tmp }.ok())
E
t onexit-fail "s:4: false: exit status 1 onExit: s:3: exit() inside onExit: the script is already ending, with its own status onExit: s:2: division by zero status 1/1" <<'E'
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
t re-dollar-name "s:2: '\$p' in re { } is the end anchor, then 'p'; a pattern held in a value is p.toRegex(), and \${p} puts its text in as plain characters [R2]/2" <<'E'
val p = ".*\\.md"
println("README.md".matches(re { $p }))
E
# Groovy habits: ternary, new, catch (Type e), name: value, sum { }, keySet, String.format, *., <=>, annotations
t groovy-ternary "s:2: dialectsh script has no ?: ternary: write if (c) a else b [D2]/2" <<'E'
val x = 3
val y = x > 2 ? "big" : "small"
E
t groovy-new "s:1: dialectsh script has no 'new': a data class is called as P(…); a file is read with run { cat f }, JSON with s.parseJson() [D2]/2" <<'E'
val d = new File("x")
E
t groovy-catch "s:1: a catch is written catch (e: Exception), or catch (e) for any [D2]/2" <<'E'
try { } catch (Exception e) { }
E
t groovy-named "s:1: a named argument is written name = value [D2]/2" <<'E'
task("x", desc: "y") { }
E
t groovy-sum-block "s:1: sum takes no arguments, not 1; with a block it is sumOf { … }/1" <<'E'
println([1, 2].sum { it })
E
t groovy-spread "s:2: dialectsh script has no spread '*.': write xs.map { it.name } [D2]/2" <<'E'
val l = [1]
println(l*.toString())
E

# exact numbers at the integer-only places and the boundaries (spec/10-dsh.md "Numbers")
t exact-bounds "take needs a count (an integer, 0 or more), not 0.5; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() an index is an integer, not a rational (0.5); '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() a range needs two integers, not a rational; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() '%' takes integers (it is Kotlin's rem), not 0.5; '/' is exact in dialectsh script: if that came from a division, write a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b) step needs a positive integer, not 0.5; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt() find: the start is a character index 7 0.33 0.33 1.5 5/6 sql: the fraction 1/3 has no decimal form, so it cannot be a parameter (SQLite has integers and REAL); write x.decimal(n), x.toDouble(), or x.toString() for TEXT true [[x: 9223372036854775807, y: 4611686018427387904, z: -9223372036854775808, w: -4611686018427387905]] [[x: 9223372036854775806, y: -9223372036854775808]]/0" <<'E'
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

# Kotlin's (Java's) %.Nf rounds half up on the shortest decimal of a Double; a Double becomes exact by decimal(n)
t exact-round "7.3 0.13 0.13 2.68 0.13 3 -2 -3 a number has no method 'toRational'; dialectsh script says x.decimal(n): a Double rounded to n places, exact true/0" <<'E'
println("%.1f".format(7.25), "%.2f".format(0.125), "%.2f".format(0.125.toDouble()), "%.2f".format(2.675.toDouble()), 0.125.toDouble().decimal(2))
println(2.5.roundToInt(), (-2.5).roundToInt(), (-2.5).decimal(0))
val o = "[0.1]".parseJson()
try { o[0].toRational() } catch (e) { println(e.message) }
println(o[0].decimal(2) == 0.1)
E

# ranges past 2^62, decimal and %f with wide arithmetic, numbers as text for the sh library
t exact-sweep "the range has more elements than fit in 64 bits, so no size; loop over it with for -9223372036854775808 0 -9223372036854775808 [9223372036854775800, 9223372036854775803, 9223372036854775806] [-9223372036854775808, -9223372036854775807] 10000000000.000000 0.3333333333333333 33555456.03 33555456 [   -0.13|2.50    |-0002.68|+7.3| 0.5|3] 3 3 {\"0.5\":1,\"2\":2} null true false true s:12: exit needs a status from 0 to 255, not 256/1" <<'E'
try { println((0..9223372036854775807).size) } catch (e) { println(e.message) }
for (i in (-9223372036854775807 - 1)..9223372036854775807) { println(i); break }
println((9223372036854775807 downTo 0).last, (9223372036854775807 downTo -9223372036854775807 - 1).last, (9223372036854775800..9223372036854775807 step 3).toList(), (-9223372036854775807 - 1 until -9223372036854775806).toList())
println("%f".format(10000000000), "%.16f".format(1 / 3), "%.2f".format(1099511627776 / 32767), (1099511627776 / 32767).roundToInt())
println("[%8.2f|%-8.2f|%08.2f|%+.1f|% .1f|%.0f]".format(-1 / 8, 2.5, -2.675, 7.25, 1 / 2, 2.5))
env.N = 3
println(run { sh -c "echo \$N" }.text(), run { cat }.input(3).text(), [0.5: 1, 2: 2].toJson())
val m = [0.0009765625: "a"]
println(m["5404319552844598272.0".parseJson()], 1.toDouble() in [1: 0], 9007199254740992.toDouble() == 9007199254740993)
val x = 9007199254740992.toDouble()
println(x < 9007199254740993)
exit(256)
E

# a fraction is a box: a numerator and a denominator of 64 bits each
t exact-wide "100.017117585 true false 100 100.02 100.017 0.45359237123456 -0.45359237123456 true [1, 100, 100.017117585] [0.45359237123456: 2] true {\"0.45359237123456\":2} 1.9799315994393973883056640625 number overflow: the exact result of 1.9799315994393973883056640625 * 1.05 is too large to keep exactly (dialectsh keeps a numerator and a denominator of 64 bits each); convert one operand first: x.toDouble() (approximate), or round: x.decimal(n) true s:15: 100.017117585 has a fraction part, so it is not a command argument (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()/1" <<'E'
val kg = 220.5 * 0.45359237
println(kg, kg is Rational, kg is Int, kg.roundToInt(), kg.decimal(2), "%.3f".format(kg))
val lit = 0.45359237123456
println(lit, -lit, kg / 0.45359237 == 220.5, [kg, 1, 100].sorted())
val m = [:]
m[lit] = 1
m[lit * 2 / 2] = 2
println(m, m.keys[0] === lit, m.toJson())
var x = 1
for (i in 0 until 14) x = x * 1.05
println(x)
try { x * 1.05 } catch (e) { println(e.message) }
sleep(1 / 4611686018427387903)
println(run { echo ${kg.roundToInt()} }.text() == "100")
run { echo $kg }
E

# a rounding at the edge, a wide floorDiv/mod, toDouble is the nearest Double, .input's text
t exact-wide-edges "4611686018427387904 roundToInt: 9.3e+18 does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); keep it as text, or x.toDouble() 6 0.999999999999999997397914786034789358382113277912139892578125 false 1/3 has a fraction part, so it is not a command argument (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt() 0.5/0" <<'E'
try { println((4611686018427387903 + 0.5).roundToInt()) } catch (e) { println(e.message) }
try { println(9.3e18.toDouble().roundToInt()) } catch (e) { println(e.message) }
val b = 1 + 1 / 2305843009213693952
println(7.floorDiv(b), 7.mod(b), 0.830388368595748906 == "0.830388368595748906".toDouble())
try { println(run { cat }.input(1 / 3).text()) } catch (e) { println(e.message) }
println(run { cat }.input(0.5.toDouble()).text())
E

# hints for Kotlin's x.pow(n), maxOf { }, compareTo
t round20-hints "a number has no method 'pow'; dialectsh script says pow(x, n) a list has no method 'maxOf'; dialectsh script says map { … }.max(), or maxBy { … } for the element 1/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message) } }
val x = [1.5][0]
val xs = [[1]][0]
t { x.pow(2) }
t { xs.maxOf { it } }
println(x.compareTo(1))
E

# Kotlin's ',' format flag groups digits; only for %d and %f
t format-group "1,234,567.89|1,234,567|-1,000|+10,000.0|    1,234.50|42          |-0001,234.50|1,000|999|0.33 format: ',' groups the digits of a number for %d and %f, not a string/0" <<'E'
println("%,.2f|%,d|%,d|%+,.1f|%,12.2f|%-,12d|%0,12.2f|%,.0f|%,d|%,.2f".format(1234567.891, 1234567, -1000, 9999.95, 1234.5, 42, -1234.5, 999.6.toDouble(), 999, 1/3))
try { "%,s".format("a") } catch (e) { println(e.message) }
E

# a map's lambdas take k, v; a one-parameter lambda (Kotlin's entry) is refused
t map-it "a=1 [2, 4] [1, 2] [key: a, value: 1] [key: b, value: 2] [b: 2] [a=2] [a: 1, b: 2]/0" <<'E'
val m = [a: 1, b: 2]
fun t(f) { try { f() } catch (e) { println(e.message) } }
m.filter { k, v -> v < 2 }.forEach { k, v -> println("$k=$v") }
println([1, 2].map { it * 2 }, m.entries.map { it.value })
t { m.forEach { println(it) } }
t { println(m.filter { e -> e.value > 1 }) }
t { println(m.filter { it.key == "a" }.map { "${it.key}=${it.value + 1}" }) }
m.forEach { }
println(m)
E
# a stored one-parameter lambda gets the entry as one written at the call does (a hidden trace parameter is not counted);
# a two-parameter one gets k, v; level 3 too
for u in "" 3; do DSH_UNTRUSTED=$u t "map-stored-lambda${u:+-$u}" "[1, 2] [b: 2] 1 [a: a, b: b] [a1, b2] a/0" <<'E'
val m = [a: 1, b: 2]
val f = { e -> e.value }
val p = { e -> e.value > 1 }
val g = { k, v -> k + v }
println(m.map(f), m.filter(p), m.count(p), m.mapValues { e -> e.key }, m.map(g))
m.forEach({ e -> if (e.value == 1) println(e.key) })
E
done
# the same for a lambda that uses it, stored in a value or passed on by a function: forEach, map, filter, mapValues and
# count give it the entry, inline or stored alike ({ it } used to give the key once stored); any and all are list
# methods, on m.entries; level 3 too
for u in "" 3; do DSH_UNTRUSTED=$u t "map-stored-it${u:+-$u}" "[[key: a, value: 1]] [[key: a, value: 1]] [a, b] [a, b] [b: 2] [b: 2] 1 1 [a: 10, b: 20] [a: 10, b: 20] a a [a, b] true false true false/0" <<'E'
val m = [a: 1, b: 2]
val f = { it }
println([a: 1].map { it }, [a: 1].map(f))
val k = { it.key }
val p = { it.value > 1 }
val t = { it.value * 10 }
println(m.map { it.key }, m.map(k), m.filter { it.value > 1 }, m.filter(p), m.count { it.value > 1 }, m.count(p), m.mapValues { it.value * 10 }, m.mapValues(t))
val pr = { if (it.value == 1) println(it.key) }
m.forEach { if (it.value == 1) println(it.key) }
m.forEach(pr)
fun keysOf(m, g) = m.map(g)
println(keysOf(m) { it.key })
println(m.entries.any { it.value > 1 }, m.entries.all(p), m.entries.any(p), m.entries.all { it.value > 1 })
E
done


# Groovy's regex operators and habits name dsh's forms; maxBy compares list keys as sortedBy does
t groovy-find "s:1: dialectsh script has no '=~' (Groovy's find): write re { … }.find(s), or re { … }.containsMatchIn(s) for a Boolean [D2]/2" <<'E'
val r = "a" =~ "b"
E
t groovy-match "s:1: dialectsh script has no '==~' (Groovy's whole match): write re { … }.matches(s) [D2]/2" <<'E'
val r = "a" ==~ "b"
E
t groovy-slashy "s:1: a regex is re { … } in dialectsh script (Groovy's /…/ is not a string here) [D2]/2" <<'E'
val r = /abc/
E
t groovy-def-fun "s:1: dialectsh script has no 'def': write fun for a function [D2]/2" <<'E'
def retry(n) { }
E
t groovy-thread "s:1: unknown name 'Thread'; sleep(seconds) pauses the script: sleep(0.25) for 250 ms [D5]/2" <<'E'
Thread.sleep(100)
E
t groovy-maxby-match "[a: 1, b: 3] a condition needs a Boolean, not a Match; test it: x != null/0" <<'E'
println([[a: 1, b: 2], [a: 1, b: 3], [a: 0, b: 9]].maxBy { [it.a, it.b] })
try { if (re { a }.find("a")) println(1) } catch (e) { println(e.message) }
E

# sh habits in code name dsh's forms
t sh-in-code-echo "s:2: this looks like a shell command; write run { echo \$i } [D12]/2" <<'E'
for (i in 1..3) {
  echo $i
}
E
t sh-in-code-if "s:1: a command in dialectsh script is run { echo … } [D12]/2" <<'E'
if (2 > 1) echo yes
E
t sh-in-code-ls "s:2: unknown name 'ls'; this looks like a shell command; write run { ls -l } [D5]/2" <<'E'
for (i in 1..3) {
  ls -l
}
E
# blind test 171: a line of shell in a script is told with the run { } it wants
t sh-in-code-line "s:1: this looks like a shell command; write run { head -n 5 app.log } [D12]/2" <<'E'
head -n 5 app.log
println(1)
E
t sh-in-code-line2 "s:2: this looks like a shell command; write run { du -sh . } [D12]/2" <<'E'
println(1)
du -sh .
E
t sh-in-code-line3 "s:1: unknown name 'uniq'; this looks like a shell command; write run { uniq -c } [D5]/2" <<'E'
uniq -c
E
t sh-in-code-long "s:1: this looks like a shell command; write run { grep -c ERROR app.log a-rather-long-file-name.log … } [D12]/2" <<'E'
grep -c ERROR app.log a-rather-long-file-name.log another-one.log third.log
E
# a declared name is not taken for a command
t sh-in-code-declared "s:2: one statement per line; put ';' between statements [D12]/2" <<'E'
val head = 3
head -n 5 app.log
E
# blind test 198: a word after an unquoted '|' run as a command
t run-pipe-in-word "s:1: %s: not found (a '|', ';' or '&' in a word ends the command: quote the word that holds it, as 'a|b')/127" <<'E'
run { echo a|%s }
E
# blind test 185: a path on its own line (the write left out)
t path-dropped "s:2: a path on its own line is dropped: File(…) / name only names the file; to write it: (File(…) / name).writeText(text) [D36]/2" <<'E'
for (r in [1]) {
  File("conf") / "x.conf"
}
E
# blind test 207: Kotlin's infix matches
t infix-matches "2 true false true 4/0" <<'E'
val d = ["2026-01-02", "x-1", "2026-1-1"]
val bad = d.filter { !(it matches re { \d{4}-\d{2}-\d{2} }) }.size
println(bad, "abc" matches re { a.c }, "abcd" matches re { a.c }, "12" matches re { [0-9]+ } && true)
val matches = 3
println(matches + 1)
E
t sh-env-name "s:1: unknown name 'HOME'; the environment is env.HOME (in a command \${env.HOME}) [D5]/2" <<'E'
run { echo $HOME }
E
t sh-for "s:1: dialectsh script's loop is for (x in xs) { … }: for (i in [1, 2, 3]), for (f in glob(\"*.txt\")), for (i in 1..3) [D2]/2" <<'E'
for i in 1 2 3; do echo $i; done
E
t sh-if-test "s:1: dialectsh script's if is if (condition) { … }; a test of sh is run { test -f x }.ok() [D2]/2" <<'E'
if [ -f x ]; then echo y; fi
E
t sh-jobs "s:1: 'jobs' is not a command here; a job is a value: val j = run { … }.start(), then j.wait() or j.kill() [E19]/2" <<'E'
run { jobs }
E

# edges of exact numbers, ',' with %d, JSON names, map lambdas via ?.
t exact-number-edges "4611686018427387904 integer overflow: the result of 'floorDiv' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble() toJson: two keys become the JSON name \"1\" (an integer and a string); a JSON object's names are text 4503599627370497 0 true 100000000000000000.1 0.0000000000000000002 0.00000000000000000021684043449710088680149056017398834228515625 -0.00|-0.00|0.00|0.13 1,000 format: %d takes no precision (.5) with ',' [[key: a, value: 7]] true 0 1/4611686018427387903 has a fraction part, so it is not a command argument (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt() false false false true/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message) } }
t { println((4611686018427387903 + 0.5).floorDiv(1.toDouble())) }
t { println(9.3e18.toDouble().floorDiv(1)) }
t { println([1: 1, "1": 2].toJson()) }
println(4503599627370497.toDouble().roundToInt(), 0.49999999999999994.toDouble().roundToInt())
val x = 220.5 * 0.45359237
println(x.decimal(18) == x, 100000000000000000.1, 2e-19, pow(2, -62))
println("%+,.2f|%.2f|%,.2f|%.2f".format(-0.001, -0.001.toDouble(), 1e-30.toDouble(), 0.125.toDouble()))
println("%,d".format(1000.toDouble()))
t { "%,.5d".format(12) }
val m = [a: 7]
t { println(m?.map { it }) }
val Thread = 1
val Z = 2
println(Thread<Z, 0)
data class Vars(val RATE)
t { run { true }.env(Vars(1 / 4611686018427387903)).ok() }
println(1/1024 == 5.404319552844598272e18.toDouble(), 1/1024 === 5.404319552844598272e18.toDouble(), 1 === 1.0.toDouble(), 2 === 2)
E

# a SQL row knows its columns; split/replace refuse regex escapes; Java's forms
t java-row "a 5 null the row has no column 'totl' (it has Customer, total); r[\"totl\"] gives null for a column that may be missing/0" <<'E'
val db = sqlite.memory()
sql(db) { create table o(customer text, total integer) }
sql(db) { insert into o values ('a', 5) }
val r = sql(db) { select customer as Customer, total from o }[0]
println(r.Customer, r.total, r["totl"])
try { println(r.totl) } catch (e) { println(e.message) }
E
t java-split "split takes text, not a regex: this string holds no \"\\\\.\", though the regex \\. matches in it; for the regex write split(re { \\. }); for the text with its backslashes, split(re { \\\\\\. }) plain text D:\\x [abc] [1, 2, 3] [a, b] a b true|false|TRUE/0" <<'E'
try { "1.2.3".split("\\.") } catch (e) { println(e.message) }
println("plain text".replace("\\*", "*"), "D:\\x".replace("C:\\data\\", "/mnt/"), "abc".split("\\d"))
println("1.2.3".split(re { \. }), "a\\.b".split("\\."))
print("a%nb%n%b|%b|%B%n".format(1, null, true))
E
t java-dataclass-body "s:1: a data class has no body in dialectsh script: write its functions outside, taking it: fun total(m) = m.a + m.b [D2]/2" <<'E'
data class Money(val a, val b) {
  fun plus(o) = 1
}
E
t java-for "s:1: dialectsh script's loop is for (l in xs): no type before the name [D2]/2" <<'E'
for (String l : ["a"]) println(l)
E
t java-switch "s:3: dialectsh script has no switch/case: write when (x) { 1 -> … ; in 2..3 -> … ; else -> … } [D2]/2" <<'E'
val x = 1
switch (x) {
case 1: println(1)
}
E
t java-date "s:1: unknown name 'LocalDate'; a time in dialectsh script is a number of seconds since 1970 UTC: now(), \"2026-11-29T10:15:00Z\".toEpoch(), t.utcText(\"%Y-%m-%d\"), t.localText(); a duration is a difference of seconds [D5]/2" <<'E'
val d = LocalDate.now()
E

# a map looked up by a map or list is an error; a list's own words; one-word commands
t py-lookup "a map key is a string, number or Boolean, not a map; for (e in m) gives entries: e.key and e.value, or for ((k, v) in m) false false a map key is a string, number or Boolean, not a list; for a list, a joined string can be the key: k.joinToString(\",\") x: No such file 1/0" <<'E'
val d = [a: 1]
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { for (k in d) println(d[k]) }
t { [1] in d }
t { d.containsKey([1]) }
t { [1].groupBy { [it, 2] } }
t { run { "/tmp/no such dir/x" } }
for ((k, v) in d) println(d[k])
E
t py-argv-dash "s:2: argument 1 of ls starts with '-' (a value is never an option, in a list too): a command kept in a list holds no options; write them in the block (run { ls -l … }), or pass the list on as options and all: \${xs!}/1" <<'E'
val argv = ["ls", "-l", "/tmp"]
run { $argv }
E
t py-cmd-line "s:2: 'ls /nonexistent': not a command: a value is one word, all of its text; give the words as a list (run { \$words }), or a command line to sh: run { sh -c \$line }/127" <<'E'
val cmd = "ls /nonexistent"
run { $cmd }
E

# a used lambda ending in run { } is refused (D29); a / n * n and when (a / b) over whole
# numbers are Kotlin's integer division habit (D30); ln; split(sep, 1); an entry tested with in; replace takes text
t tb-lambda-run "s:2: this lambda's value is used, but it ends in run { }, which runs the command and gives null; write run { … }.ok() for a test, .text() for the output, .status() for the exit status [D29]/2" <<'E'
val xs = ["a", "b"]
println(xs.filter { run { test -n $it } })
E
t tb-lambda-run-ok "[a] [a] [a] 2/0" <<'E'
val xs = ["a", ""]
println(xs.filter { run { test -n $it }.ok() }, xs.take(1).map { run { echo $it }.text() }, xs.take(1).map { it })
xs.forEach { run { true } }
val js = xs.map { run { true }.start() }
js.forEach { it.wait() }
println(js.size)
E
# a / n * n is a again: '/' is exact, so the quotient composes (a divisibility test is a % n == 0, Kotlin's truncation
# (a div n) * n); the same with a name for the quotient (spec/10 "/")
t tb-div "80 7.0 75/0" <<'E'
val s = 75
println(80 / 10 * 10, 7.toDouble() / 2 * 2)
println(s / 10 * 10)
E
t tb-div-neg "-6 -8 -8 7/0" <<'E'
println((-7 / 2).toInt() * 2, (-7).floorDiv(2) * 2)
println(-8 / -2 * -2)
println(7 / -2 * -2)
E
t tb-when-div "seven other/0" <<'E'
val s = 75
when (70 / 10) { -1 -> println("neg"); 7 -> println("seven"); else -> println("other") }
when (s / 10) {
  7 -> println("seven")
  8, 9 -> println("more")
  else -> println("other")
}
E
# a range holds integers, so 'in' a range with 7.5 is an error: the same for the quotient inline and named
t tb-when-div-range "s:3: 'in' a range: 7.5 is not an integer, and a range holds integers only; compare the bounds (x >= a && x <= b), or round first: x.roundToInt() s:5: 'in' a range: 7.5 is not an integer, and a range holds integers only; compare the bounds (x >= a && x <= b), or round first: x.roundToInt()/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
val s = 75
t { when (s / 10) { 7 -> println("seven"); in 8..9 -> println("more"); else -> println("other") } }
val q = s / 10
t { when (q) { 7 -> println("seven"); in 8..9 -> println("more"); else -> println("other") } }
E
# extracting the quotient into a name changes nothing: no rule keyed on how a / n * n is written; zero and overflow
# still fail, inline and named alike
t tb-div-extract "7 7 7 7 7 other other division by zero division by zero number overflow number overflow 7 7 true true/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message.substringBefore(":")) } }
val n = 2
val q = 7 / n
println(7 / n * n, q * n, 7 / n * (n), n * (7 / n), (7 / 2) * 2)
when (7 / 2) { 3 -> println("three"); else -> println("other") }
when (q) { 3 -> println("three"); else -> println("other") }
t { 7 / 0 * 0 }
val z = 0
t { val r = 7 / z; r * z }
t { -9223372036854775808 / 3 * 3 }
t { val m = -9223372036854775808 / 3; m * 3 }
println(7 / 0x2 * 0x2, 7 / 1_0 * 10)
println(7 % 2 == 1 && (7 div 2) * 2 == 6, 8 % 2 == 0)
E
t tb-div-ok "37.5 75 75 seven and a half seven/0" <<'E'
val s = 75
println(s / 10 * 5, s * 10 / 10, s / 2.0 * 2.0)
when (s / 10) { 15 / 2 -> println("seven and a half"); else -> println("other") }
when (s.floorDiv(10)) { 7 -> println("seven"); else -> println("other") }
E
t tb-misc "0.0 -0.6931471805599453 ln(0) has no value: ln takes a number above 0 [k=v=w] [k, v=w] a map key is a string, number or Boolean, not a map; for (e in m) gives entries: e.key and e.value, or for ((k, v) in m) false false a*b C:/Users/x/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { ln(1) }
t { ln(1 / 2) }
t { ln(0) }
t { val n = 1; "k=v=w".split("=", n) }
t { "k=v=w".split("=", 2) }
val d = [a: 1]
val o = [a: 0]
t { for (k in d) println(k in o) }
t { [1] in d }
t { "{\"key\": \"a\", \"value\": 1}".parseJson() in d }
t { "a*b".replace("\\*", "*") }
t { "C:\\Users\\x".replace("\\", "/") }
E
t tb-split1 "s:1: split(sep, 1) is the whole string (a limit counts pieces, as in Kotlin); to split once write split(sep, 2) [D30]/2" <<'E'
println("1.2.3".split("\\.", 1))
E
t tb-let-run "ok/0" <<'E'
val d: String? = "/tmp"
d?.let { run { true } }
println([a: 1].getOrElse("b") { run { true } } ?: "ok")
E
# transparent grouping (spec/10 "Transparent grouping"): parentheses never decide statement
# or value; a command block in parentheses as a statement or a lambda's last line is D29 (it used to capture and drop).
# A try whose bodies end in a command and a let whose value is used are D29 at the end of a lambda; nested run is E14
GP="parentheses do not capture a command's output: write run { … }.text() for the output, or drop the parentheses to run it"
GV="this lambda's value is used, but it ends in run { }, which runs the command and gives null;"
GW="write run { … }.ok() for a test, .text() for the output, .status() for the exit status"
t group-paren-stmt "s:2: $GP [D29]/2" <<'E'
println("a")
(run { echo hi })
E
ck group-load "s:1:1: $GP [D29] s:2:1: $GP [D29] s:3:1: $GP [D29] s:4:1: $GP [D29] s:5:1: $GP [D29] s:7:3: $GP [D29] s:10:1: $GV $GW [D29]\
 s:11:1: $GV $GW [D29] s:12:1: $GV $GW [D29]/1" <<'E'
println([1].map { (run { echo hi }) })
fun g() { ((run { echo hi })) }
1.let { (run { echo hi }) }
[1].forEach { (run { echo $it }) }
val f = { (run { echo hi }) }
fun h(c) {
  if (c) { (run { echo hi })
    return "y" }
  return "x" }
println([1].map { try { run { echo hi } } catch (e) { run { echo err } } })
val v = 1.let { run { echo hi } }
println([1].map { it.let { run { echo hi } } })
E
t group-nested-run "s:1: no brace expansion; quote '{' [E14]/2" <<'E'
println([1].map { run { run { echo hi } } })
E
# early return inside a grouped block: the operand of return is a value, parentheses or not, as is an initializer and a
# branch used as a value; let as a statement and also run the command; { { run { } } } gives a lambda
t group-value "hi x hi x [hi] a b c d e f 1 [function]/0" <<'E'
fun f(c) { if (c) { return (run { echo hi }) }
  return "x" }
fun g(c) { if (c) { return run { echo hi } }
  return "x" }
println(f(true), f(false), g(true), g(false), [1].map { (run { echo hi }.text()) })
val v = (run { echo a })
println(v, if (true) { (run { echo b }) } else "x")
1.let { run { echo c } }
val x: Int? = 2
x?.let { y -> y.let { run { echo d } } }
[1].forEach { it.let { run { echo e } } }
println(1.also { run { echo f } }, [1].map { { run { echo hi } } })
E

# design note items 5 and 4 (user's go): descending sort keys get a hint; named regex groups
t sort-desc-hint "s:2: unknown name 'compareByDescending'; sortedBy { [first key, second key] }; a descending text key: sort twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: sortedBy { [it.dept, -it.n] } [D5]/2" <<'E'
val xs = [[d: "a", n: "x"]]
println(xs.sortedWith(compareByDescending { it.d }))
E
t re-named "2026 11 null Groups(year=2026, mon=11, day=null) Groups has no property 'yeer'; the pattern names year, mon, day [2026, 1999] 11/2026 Match has no property 'named'; a match has value, start, end and groups (groups[0] the whole match, groups[1] the first group), and named when the pattern names its groups: (?<year>…) re: a group name is used twice; give each group its own name/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val r = re { (?<year>\d{4})-(?<mon>\d\d)(-(?<day>\d\d))? }
val m = r.find("on 2026-11 ok")
println(m.named.year, m.named.mon, m.named.day, m.named)
t { m.named.yeer }
println(r.findAll("2026-10-03 1999-01").map { it.named.year })
println(r.replace("2026-11") { "${it.named.mon}/${it.named.year}" })
t { re { (\d+) }.find("a1").named }
t { "(?J)(?<a>x)|(?<a>y)".toRegex() }
E

# dates are seconds since 1970 UTC (exact), ISO 8601 text, strict parsing; the local offset is the
# zone's rule for that date (DST); the same at level 3 (untrusted3.sh dates-l3)
t dates "1795947300 2026-11-29T10:15:00Z 2026-09-30 10:15:00 Wed 273 +0000 2026-11-29T09:15:00.125Z 0 Wednesday 01 March 2000 05:29:59 toEpoch: \"2026-10-29\" is a date alone: for its start in UTC write s + \"T00:00:00Z\" toEpoch: \"2026-10-29 10:15:00\" has a space for T: write s.replace(\" \", \"T\"), and its zone; or for local time s.toEpochLocal() toEpoch: \"2026-11-29T10:15:00\" has no zone, and dialectsh does not guess one: write s + \"Z\" if it is UTC, its offset (+01:00), or s.toEpochLocal() for the local zone toEpoch: \"2026-02-30T10:15:00Z\" is not a date of the calendar toEpoch: \"2026-11-29T10:15:60Z\" is not a time of day (00:00:00 to 23:59:59; POSIX time has no leap second) toEpoch: \"2026-11-29T10:15:00+0100\" has the zone '+0100'; a zone is Z or ±hh:mm (±hh:mm:ss for an old local mean time) utcText: the pattern \"yyyy-MM-dd\" has no % field; dialectsh script's fields are strftime's: %Y %m %d %e %H %M %S %F %T %j %a %A %b %B %z %:z %Z %s %% (\"%Y-%m-%d\", not \"yyyy-MM-dd\") utcText: '%Q' is not a field; the fields are %Y %m %d %e %H %M %S %F %T %j %a %A %b %B %z %:z %Z %s %% utcText: 5387841901/3 has no decimal fraction of a second; round it: t.decimal(3) utcText takes exact seconds, not the Double 1.5; write t.decimal(3).utcText() true utcText: -62135596801 is outside the years 1 to 9999 0001-01-01T00:00:00Z 9999-12-31T23:59:59Z/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val a = "2026-11-29T10:15:00Z".toEpoch()
println(a, a.utcText(), (a - 60 * 86400).utcText("%F %T %a %j %z"))
println("2026-11-29T10:15:00.125+01:00".toEpoch().utcText())
println("1970-01-01T00:00:00Z".toEpoch(), "2000-02-29T23:59:59-05:30".toEpoch().utcText("%A %d %B %Y %H:%M:%S"))
t { "2026-10-29".toEpoch() }
t { "2026-10-29 10:15:00".toEpoch() }
t { "2026-11-29T10:15:00".toEpoch() }
t { "2026-02-30T10:15:00Z".toEpoch() }
t { "2026-11-29T10:15:60Z".toEpoch() }
t { "2026-11-29T10:15:00+0100".toEpoch() }
t { a.utcText("yyyy-MM-dd") }
t { a.utcText("%Q") }
t { (a + 1 / 3).utcText() }
t { 1.5.toDouble().utcText() }
println(now() > 1764000000)
t { (-62135596801).utcText() }
println((-62135596800).utcText(), 253402300799.utcText())
E
zt America/New_York dates-local "2026-07-01T08:00:00-04:00 2026-01-15 07:00:00 -0500/0" <<'E'
println("2026-07-01T12:00:00Z".toEpoch().localText(), "2026-01-15T12:00:00Z".toEpoch().localText("%F %T %z"))
E
# digits after the seconds without a point, offsets, the range at both ends, huge Doubles, NaN;
# an offset with seconds reads back (Monrovia 1930: -00:44:30)
t dates-edges "toEpoch: \"2026-11-29T10:15:00123Z\" is not ISO 8601 with a time and a zone; write ISO 8601: 2026-11-29T10:15:00Z, or with its offset: 2026-11-29T10:15:00+01:00 utcText: 4.611686018427388e+18 is outside the years 1 to 9999 utcText: NaN is not a time toEpoch: \"2026-11-29T10:15:00+18:59\" has the offset +18:59, past ±18:00 toEpoch: \"2026-11-29T10:15:00+00:60\" has the offset +00:60: minutes and seconds go to 59 toEpoch: \"9999-12-31T23:59:59-01:00\" is outside the years 1 to 9999 in UTC 1930-06-01T12:00:00Z/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "2026-11-29T10:15:00123Z".toEpoch() }
t { 4611686018427387903.toDouble().utcText() }
t { (0.0.toDouble() / 0.0).utcText() }
t { "2026-11-29T10:15:00+18:59".toEpoch() }
t { "2026-11-29T10:15:00+00:60".toEpoch() }
t { "9999-12-31T23:59:59-01:00".toEpoch() }
t { "1930-06-01T11:15:30-00:44:30".toEpoch().utcText() }
E
zt Africa/Monrovia dates-lmt "1930-06-01T11:15:30-00:44:30 0 -004430/0" <<'E'
val t = "1930-06-01T12:00:00Z".toEpoch()
println(t.localText(), t.localText().toEpoch() - t, t.localText("%z"))
E

# design note item 2: CSV, RFC 4180 and strict (rows like SQL rows, values text, BOM dropped, errors with the line)
t csv "2 Ann 12.50 says \"hi\", ok [two, lines] 19.5 the row has no column 'naem' (it has name, amount, note); r[\"naem\"] gives null for a column that may be missing parseCsv: line 2 has 1 field, the header 2 parseCsv: line 3 is blank; a row with one empty field is written \"\" parseCsv: the header names 'a' twice (columns 1 and 2); parseCsvRows() reads it by position parseCsv: header column 2 has no name; for a file without a header use parseCsvRows() parseCsv: line 2: a quote inside an unquoted field (5\" disk); quote the field and double the quote: \"5\"\" disk\" parseCsv: line 2: text after a closing quote; a quote inside a quoted field is doubled: \"\" parseCsv: line 1: a CR that is not followed by LF parseCsv: the quoted field that starts on line 2 has no closing quote [] [] [[a, b, ]] [[x: ], [x: y]] [[a: 1, b: 2]] parseCsv: the separator is one ASCII character, not a quote or a line end, like \";\" name,n \"A, B\",0.5 \"q\"\"x\",  a;true b;2.5  toCsv: 1/3 has no decimal form; round it: x.decimal(n), or x.toDouble() toCsv: element 2 has no key 'a' (the header comes from the first) toCsv: a field is text, a number, a Boolean or null, not a list; join it first: joinToString(\" \") toCsv: each element is a row, a map or a list, not an integer A, B [x, y] 'size' on a map read from data could be its field or its count: write m[\"size\"] for the field (null when missing), m.count() for the count 3/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val text = "\uFEFFname,amount,note\r\nAnn,12.50,\"says \"\"hi\"\", ok\"\r\nBob,7,\"two\nlines\"\r\n"
val rows = text.parseCsv()
println(rows.size, rows[0].name, rows[0].amount, rows[0].note, rows[1].note.lines())
println(rows.map { it.amount.toRational() }.sum())
t { rows[0].naem }
t { "a,b\n1\n".parseCsv() }
t { "a,b\n1,2\n\n3,4\n".parseCsv() }
t { "a,a\n1,2\n".parseCsv() }
t { "a,\n1,2\n".parseCsv() }
t { "a\n5\" disk\n".parseCsv() }
t { "a\n\"x\"y\n".parseCsv() }
t { "a\r1\n".parseCsv() }
t { "a\n\"open\n".parseCsv() }
println("".parseCsv(), "a,b\n".parseCsv(), "a,b,\n".parseCsvRows(), "x\n\"\"\ny\n".parseCsv())
println("a;b\n1;2\n".parseCsv(";"))
t { "a".parseCsv(";;") }
println([[name: "A, B", n: 1 / 2], [name: "q\"x", n: null]].toCsv())
println([["a", true], ["b", 2.5]].toCsv(";"))
t { [[n: 1 / 3]].toCsv() }
t { [[a: 1], [b: 2]].toCsv() }
t { [[a: [1]]].toCsv() }
t { [1].toCsv() }
val back = [[name: "A, B", n: "x\ny"]].toCsv().parseCsv()
println(back[0].name, back[0].n.lines())
val s = "size\n3\n".parseCsv()
t { s[0].size }
println(s[0]["size"])
E
# probe 2: blank lines at the end are dropped by parseCsv as by readCsvTable, and both drop a BOM
t csv-tail-bom "[[a: 1, b: 2]] [[a: 1, b: 2]] [[a, b], [1, 2]] [] [[a: x  ]] parseCsv: line 2: a CR that is not followed by LF [Date, Amount] 2026-01-01 [Date, Amount] [[Date: 2026-01-01, Amount: 5]] [x, y]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
println("a,b\n1,2\n\n".parseCsv())
println("a,b\r\n1,2\r\n\r\n\r\n".parseCsv())
println("\uFEFFa,b\n1,2\n\n".parseCsvRows())
println("\n\n".parseCsv())
println("a\n\"x\n\n\"\n\n".parseCsv())
t { "a\n1\r\r\n".parseCsv() }
File("bom.csv").writeText("\uFEFFDate,Amount\r\n2026-01-01,5\r\n\r\n")
val tb = File("bom.csv").readCsvTable()
println(tb.columns(), tb.first().Date)
println(Table.fromCsv(File("bom.csv").readText()).columns())
println(File("bom.csv").readText().parseCsv())
println(Table.fromTsv("\uFEFFx\ty\n1\t2\n").columns())
E
# the Table CSV readers refuse a quote in an unquoted field and a lone CR as parseCsv does
# (spec/10, spec/16 §15.3; nu's from csv keeps taking them); the separator by name; TOML 1.0's number rules; an INI
# section name with blanks at its ends is refused, not trimmed on the way back
t csv-strict-table "Table.fromCsv: line 2: a quote inside an unquoted field (x\"y); quote the field and double the quote: \"5\"\" disk\" Table.fromCsv: line 3: a quote inside an unquoted field (x\"y); quote the field and double the quote: \"5\"\" disk\" Table.fromCsv: line 1: a CR that is not followed by LF Table.fromCsv: line 2: a CR that is not followed by LF [{\"a\":\"1\",\"b\":\"2\"},{\"a\":\"3\",\"b\":\"4\"}] x\"y readCsvTable: line 2: a quote inside an unquoted field (x\"y); quote the field and double the quote: \"5\"\" disk\" [] [[a: 1, b: 2]] [[a, b], [1, 2]] a;b 1;2  [[a: 1, b: 2]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { Table.fromCsv("a\nx\"y") }
t { Table.fromCsv("a,b\n\"q\nr\",x\"y\n") }
t { Table.fromCsv("a\r1") }
t { Table.fromCsv("a,b\n1,2\r3\n") }
println(Table.fromCsv("a,b\r\n1,2\r\n3,4\r\n").toList().toJson())
println(Table.fromCsv("a,b\n\"1\",\"x\"\"y\"\n").first().b)
File("q.csv").writeText("a,b\n1,x\"y\n")
t { File("q.csv").readCsvTable() }
println("".parseCsv(sep = ";"), "a;b\n1;2".parseCsv(sep = ";"), "a;b\n1;2".parseCsvRows(sep = ";"))
println([[a: 1, b: 2]].toCsv(sep = ";"))
println("a;b\n1;2".parseCsv(";"))
E
t toml-numbers "parseToml: line 1: bad value '01': a number has no leading zero parseToml: line 1: bad value '1__0': an underscore in a number goes between two digits parseToml: line 1: bad value '1.e2' parseToml: line 1: bad value '00.5': a number has no leading zero parseToml: line 1: bad value '0x_1': an underscore in a number goes between two digits parseToml: line 1: bad value '1e_2': an underscore in a number goes between two digits {\"a\":0,\"b\":1000,\"c\":31,\"d\":10,\"e\":1.5,\"f\":0}/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
for (s in ["a=01", "a=1__0", "a=1.e2", "a=00.5", "a=0x_1", "a=1e_2"]) t { s.parseToml() }
println("a=-0\nb=1_000\nc=0x1_f\nd=1e01\ne=1.5_0\nf=0e1".parseToml().toJson())
E
t ini-section-blanks "toIni: the section name \" x\" starts or ends with a blank, which INI drops toIni: the section name \"x \" starts or ends with a blank, which INI drops [a b: [k: v]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { [" x": [k: "v"]].toIni() }
t { ["x ": [k: "v"]].toIni() }
println(["a b": [k: "v"]].toIni().parseIni())
E
# a BOM in a first field, non-text header keys, a lone line end, empty and ragged rows, NaN
t csv-edges "3 toCsv: a header name is text, not an integer (1); a header is read back as text [] [] toCsv: element 1 has no fields; a row with no fields cannot be read back toCsv: element 1 has no keys; a row with no fields cannot be read back toCsv: element 2 has 1 field, the first 2; rows of one file have one length parseCsvRows: the separator is one ASCII character, not a quote or a line end, like \";\" toCsv: NaN is not a number a reader can take parseCsv: line 2 has 1 field, the header 2 [] [[a: 1, b: 2]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { [["\uFEFFhi", "b"]].toCsv().parseCsvRows()[0][0].length }
t { [[1: "a", "1": "b"]].toCsv() }
t { "\n".parseCsvRows() }
t { "\r\n".parseCsv() }
t { [[]].toCsv() }
t { [[:]].toCsv() }
t { [["a", "b"], ["c"]].toCsv() }
t { "x".parseCsvRows("\u00A7") }
t { [[(0.0.toDouble() / 0)]].toCsv() }
t { "a,b\n\"\"\n".parseCsv() }
t { "a,b\n\n".parseCsv() }
t { "a\tb\n1\t2\n".parseCsv("\t") }
E

# design note item 3: a started job's output, captured to unlinked files
t job-capture "started warn 100000 one one bad sh: exit status 3 o  e  2 x .text() on a job needs .capture() before .start(): val j = run { … }.capture().start() sleep: killed by signal 15 waited/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val a = run { sh -c "sleep 0.2; echo one; echo warn >&2" }.capture().start()
val b = run { sh -c "seq 1 100000" }.capture().start()
println("started")
println(b.lines().size, a.text())
println(a.text())
val c = run { sh -c "echo out; echo bad >&2; exit 3" }.capture().start()
t { c.text() }
val rj = run { sh -c "echo o; echo e >&2; exit 2" }.capture().start()
val r = rj.result()
println(r.stdout, r.stderr, r.status)
val d = run { echo x }.start()
d.wait()
t { d.text() }
val k = run { sleep 5 }.capture().start()
k.kill()
t { k.text() }
val w = run { echo waited }.capture().start()
w.wait()
println(w.text())
E
t job-capture-verb "s:1: .capture() goes with .start(): val j = run { … }.capture().start(), then j.text() [E22]/2" <<'E'
println(run { echo x }.capture().text())
E
# no fd leaks on failures, unread output meets no limit, the limit error repeats, TMPDIR named
t job-capture-edges "0 waited head: the output is larger than 67108864 bytes; read it as it comes: for (line in run { … }) head: the output is larger than 67108864 bytes; read it as it comes: for (line in run { … }) head: the output is larger than 67108864 bytes; read it as it comes: for (line in run { … }) hi a captured job cannot be detached: its output is read by text(), lines() or result()/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
for (i in 1..5) { val b = run { cat < /nonexistent/f }.capture().start(); try { b.wait() } catch (e) {} }
println(run { /bin/sh -c "ls -l /proc/\$PPID/fd | grep -c dsh-job || true" }.text())
val big = run { head -c 68000000 /dev/zero }.capture().start()
big.wait()
println("waited")
val big2 = run { head -c 68000000 /dev/zero }.capture().start()
t { big2.text() }
t { big2.text() }
t { big2.result() }
val a = run { echo hi }.capture().start()
println(a.text())
t { a.detach() }
E
TMPDIR=/nonexistent t job-capture-tmpdir "s:1: .capture() needs a temporary file in /nonexistent (TMPDIR): No such file or directory/1" <<'E'
val a = run { echo x }.capture().start()
println(a.text())
E

# a CRLF file read with cat: lines without the CR, text() without the trailing CRLF, s.lines() as Kotlin's
t crlf-lines "[b, 2, \"x\"] [[a: 1, b: 2], [a: 3, b: x]] 3 3 5 [a, b, c] 4 3 15/0" <<'E'
run { printf 'a,b\r\n1,2\r\n3,"x"\r\n' > crlf.csv }
println(run { cat crlf.csv }.lines().map { it.split(",")[1] })
println(run { cat crlf.csv }.text().parseCsv())
for (l in run { cat crlf.csv }) println(l.length)
println("a\r\nb\rc\n".lines(), run { cat crlf.csv }.lines(",").size)
val j = run { cat crlf.csv }.capture().start()
println(j.lines().size, j.text().length)
E

# kill() keeps a captured job's output and how it ended; result() takes the stderr; a lone CR at the end stays
t job-capture-kill "hi [] hi 2/0" <<'E'
val j = run { echo hi }.capture().start()
j.wait(); j.kill(); println(j.text())
val k = run { sh -c "echo hi; sleep 5" }.capture().start()
sleep(0.3)
k.kill()
val r = k.result()
println(r.stderr.lines(), r.stdout.trim(), run { printf 'a\r' }.lines()[0].length)
E
# toCsv writes a row of one empty field as "", so it reads back; a blank line before a row is no row and is refused
t csv-blank "[[]] [[a: ]] parseCsv: line 3 is blank; a row with one empty field is written \"\"/0" <<'E'
println([[""]].toCsv().parseCsvRows(), [[a: null]].toCsv().parseCsv())
try { "name\nAnn\n\nBob\n".parseCsv() } catch (e) { println(e.message) }
E

# text against a number refuses where the text reads as that number (CSV cells, command output);
# == and != (and when) refuse text that reads as a number against any number,
# equal or not; other text is unequal quietly; 'in' and indexOf as before
t text-eq-number "a b c d e f g h i false other false [1] true/0" <<'E'
fun t(tag, f) { try { f() ; println("no") } catch (e) { if (e.message.contains("for the number write s.toInt()")) println(tag) else println(e.message) } }
val rows = "qty,name\n0,a\n3,b\n".parseCsv()
val x = "0"
t("a") { rows.filter { it.qty == 0 } }
t("b") { rows.filter { it.qty != 3 } }
t("c") { x == 0 }
t("d") { 0 == x }
t("e") { "1" in [1, 2] }
t("f") { ["x", 2].indexOf("2") }
t("g") { when ("0") { 0 -> 1; else -> 2 } }
val o = run { echo 0 }.text()
t("h") { o == 0 }
val z = "0.0"
val abc = "abc"
t("i") { z == 0 }
println(abc == 0, when ("a") { 0 -> "zero"; else -> "other" })
println([1] == ["1"], rows.filter { it.qty.toInt() == 0 }.map { it.qty.toInt() + 1 }, x == "0")
E
t r2-text-eq-any-number "not root s:4: '==' compares the text \"1001\" with the number 0, which are never equal in dialectsh script (text is not read as a number): for the number write s.toInt() or s.toRational(), for the text n.toString()/1" <<'E'
val uid0 = run { sh -c "echo 0" }
if (uid0.toInt() == 0) println("not root")
val uid = run { sh -c "echo 1001" }
if (uid == 0) println("root") else println("not root")
E
t r2-text-eq-capture "s:1: '==' compares text with a number, which are never equal in dialectsh script (text is not read as a number): for the number write s.toInt(), for the text n.toString() [D2]/2" <<'E'
if (run { echo 0 } == 0) println("zero")
E
t r2-text-eq-literal "s:2: '!=' compares text with a number, which are never equal in dialectsh script (text is not read as a number): for the number write s.toInt(), for the text n.toString() [D2]/2" <<'E'
println("auto" == 4, "x" != 1)
println("3" != 3)
E
# localText refuses while the script's env.TZ differs from the zone dsh started in; milliseconds are named
zt Asia/Tokyo localtext-envtz "09 local time (localText, toEpochLocal) is in the zone dialectsh started in (TZ=Asia/Tokyo), but the script set env.TZ = \"UTC\", which its commands see; for that zone ask a command (run { date … }), or work in UTC (utcText, toEpoch with a zone); set env.TZ back for the local zone 09 utcText: 1764411300123 is outside the years 1 to 9999; for milliseconds write (t / 1000).utcText()/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { 0.localText("%H") }
env.TZ = "UTC"
t { 0.localText("%H") }
env.TZ = "Asia/Tokyo"
t { 0.localText("%H") }
t { 1764411300123.utcText() }
E

# design note item 6: local text without a zone (DST gap and repeated hour), strftime patterns, a fixed offset
zt Europe/Berlin dates-local-parse "2026-03-29T00:30:00Z gap twice 2026-10-25T00:30:00Z 2026-10-25T01:30:00.5Z zone 2026-03-29T00:30:00Z 2026-03-29T00:30:00Z 2026-03-01T09:00:00Z 2026-03-01T10:00:00.25Z 1970-01-01T01:00:00+01:00 1970-01-01 00:00:00 UTC +00:00 +0000 31 Dec 1969 18:30 -05:30 2026-03-29 01:30:00 CET +01:00/0" <<'E'
fun t(tag, f) { try { println(f()) } catch (e) { println(if (e.message.contains("does not exist")) "gap" else if (e.message.contains("twice")) "twice" else if (e.message.contains("has a zone")) "zone" else e.message) } }
t("") { "2026-03-29 01:30:00".toEpochLocal().utcText() }
t("") { "2026-03-29 02:30:00".toEpochLocal() }
t("") { "2026-10-25 02:30:00".toEpochLocal() }
t("") { "2026-10-25 02:30:00".toEpochLocal("earlier").utcText() }
t("") { "2026-10-25T02:30:00.5".toEpochLocal("later").utcText() }
t("") { "2026-10-25T02:30:00Z".toEpochLocal() }
t("") { "29/Mar/2026:01:30:00 +0100".toEpoch("%d/%b/%Y:%H:%M:%S %z").utcText() }
t("") { "29/mar/2026:01:30:00".toEpochLocal("%d/%b/%Y:%H:%M:%S").utcText() }
t("") { "Sun Mar  1 10:00:00 2026".toEpochLocal("%a %b %e %H:%M:%S %Y").utcText() }
t("") { "2026-03-01 10:00:00.250Z".toEpoch("%F %T.%N%z").utcText() }
t("") { 0.offsetText("+01:00") }
t("") { 0.offsetText("Z", "%F %T %Z %:z %z") }
t("") { 0.offsetText("-05:30", "%e %b %Y %H:%M %Z") }
t("") { 1774744200.localText("%F %T %Z %:z") }
E
# patterns are strict: the zone field decides toEpoch or toEpochLocal; no century, abbreviation or date guesses
TZ=Europe/Berlin t dates-pattern-errors "toEpoch: the pattern \"%d/%b/%Y:%H:%M:%S\" has no zone (%z, %:z); for local time write s.toEpochLocal(\"%d/%b/%Y:%H:%M:%S\") toEpoch: \"29/Mar/2026:01:30:00 +01:00\" has the zone '+01:00'; a zone is Z or ±hhmm here (%z; %:z reads ±hh:mm) toEpochLocal: \"Mon Mar  1 10:00:00 2026\" says Monday, but that date is a Sunday toEpochLocal: '%y' would guess the century; the text needs a four-digit year (%Y) toEpochLocal: the pattern \"%Y-%m-%d\" lacks the hour (%H); for a date alone add the time: (s + \" 00:00\").toEpochLocal(\"%Y-%m-%d %H:%M\") toEpoch: the pattern \"%F %T.%NZ\" has Z as text, which reads no zone; %z reads Z (and ±hhmm), %:z Z and ±hh:mm toEpoch: '%Z' (a zone's abbreviation) is not read: abbreviations are ambiguous (CST); the text needs an offset (%z, %:z) toEpochLocal: \"2026-03-01 10:00x\" has more after the pattern \"%F %H:%M\": 'x' toEpochLocal: the choice for a repeated hour is \"earlier\" or \"later\", not \"sooner\" toEpochLocal: \"1/3/2026 10:00\" does not match the pattern \"%d/%m/%Y %H:%M\" at '%d' (character 1); %d reads two digits, %e one or two toEpochLocal: the pattern \"%Y-%m-%d %H:%M %z\" reads a zone; for text with its zone write s.toEpoch(\"%Y-%m-%d %H:%M %z\")/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "29/Mar/2026:01:30:00".toEpoch("%d/%b/%Y:%H:%M:%S") }
t { "29/Mar/2026:01:30:00 +01:00".toEpoch("%d/%b/%Y:%H:%M:%S %z") }
t { "Mon Mar  1 10:00:00 2026".toEpochLocal("%a %b %e %H:%M:%S %Y") }
t { "26-03-01 10:00".toEpochLocal("%y-%m-%d %H:%M") }
t { "2026-03-01".toEpochLocal("%Y-%m-%d") }
t { "2026-03-01 10:00:00.250Z".toEpoch("%F %T.%NZ") }
t { "2026-03-01 10:00 PST".toEpoch("%F %H:%M %Z") }
t { "2026-03-01 10:00x".toEpochLocal("%F %H:%M") }
t { "x".toEpochLocal("sooner") }
t { "1/3/2026 10:00".toEpochLocal("%d/%m/%Y %H:%M") }
t { "2026-03-01 10:00 +0100".toEpochLocal("%Y-%m-%d %H:%M %z") }
E
# a choice goes after a pattern, the repeated hour names the pattern, the first and last days, %%F, fields given twice, the pattern checked before the text
zt Europe/Berlin dates-local-review "toEpochLocal: \"earlier\" is the choice for a repeated hour, so it comes after the pattern: toEpochLocal(pattern, \"earlier\") toEpochLocal: \"25/Oct/2026 02:30\" happened twice in the local zone (at +02:00, then at +01:00); say which: toEpochLocal(\"%d/%b/%Y %H:%M\", \"earlier\") or (\"%d/%b/%Y %H:%M\", \"later\") 2026-10-25T01:30:00Z 9999-12-31T11:00:00Z 0001-01-01T11:06:32Z 2026-03-01T09:00:00Z toEpochLocal: the pattern \"%F %b %H:%M\" gives the month twice: %F (%m) and %b toEpochLocal: '%Z' (a zone's abbreviation) is not read: abbreviations are ambiguous (CST); the text needs an offset (%z, %:z) offsetText: \"+01:00:30\" has seconds; an offset here is Z or ±hh:mm 2026-05-01T08:00:00Z 2026-05-01T08:00:00Z/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "2026-10-25 02:30:00".toEpochLocal("earlier", "later") }
t { "25/Oct/2026 02:30".toEpochLocal("%d/%b/%Y %H:%M") }
t { "25/Oct/2026 02:30".toEpochLocal("%d/%b/%Y %H:%M", "later").utcText() }
t { "9999-12-31 12:00:00".toEpochLocal().utcText() }
t { "0001-01-01 12:00:00".toEpochLocal().utcText() }
t { "2026-03-01 10:00 %F".toEpochLocal("%F %H:%M %%F").utcText() }
t { "x".toEpochLocal("%F %b %H:%M") }
t { "2026-13-01 10:00".toEpochLocal("%F %H:%M %Z") }
t { 0.offsetText("+01:00:30") }
t { "01 May 2026 10:00".toEpochLocal("%d %B %Y %H:%M").utcText() }
t { "01 May 2026 10:00".toEpochLocal("%d %b %Y %H:%M").utcText() }
E

# a lambda that uses it, called with no argument, is an error (Kotlin's it would be the outer one); map lambdas and repeat still pass theirs
t it-no-argument "s:2: this lambda uses it, but was called with no argument (a function's f(), getOrPut, ifEmpty … pass none), so it would be null; to use an outer lambda's it, name that parameter (forEach { x -> … x … }); to pass null, call f(null); or give the lambda a parameter { x -> … }/1" <<'E'
fun twice(f) { f(); f() }
["a"].forEach { twice { println("item $it") } }
E
t it-arguments "[5] 01 1 7/0" <<'E'
println([5].map { x -> [a: 1].getOrElse("b") { x } })
repeat(2) { print(it) }
println()
println([1].let { it.size }, [3, 4].sumOf { it } )
E
# Kotlin's destructured lambda parameter names the map's k, v
t lambda-destructure "s:2: a lambda's parameters have no parentheses (no destructuring): a map's forEach, map, filter … give the key and the value, { k, v -> … }; for a list of pairs write { p -> val (k, v) = p … } [D2]/2" <<'E'
val m = [a: 1]
m.forEach { (k, v) -> println(k) }
E
# --${flag?} is the option or no argument; quoted and other words keep the empty piece; empty text is refused
t dash-maybe "<a><b> <a><--><b><x--><--name=> <a><--verbose><-verbose><b> argument 3 of printf is only dashes ('--'): for no option give null, not empty text: --\${flag?} with flag = if (v) \"verbose\" else null <--x>/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message) } }
var flag: String? = null
run { printf '<%s>' a --${flag?} b }
println()
run { printf '<%s>' a "--${flag?}" b x--${flag?} --name=${flag?} }
println()
flag = "verbose"
run { printf '<%s>' a --${flag?} -${flag?} b }
println()
flag = ""
t { run { printf '<%s>' a --${flag?} b } }
val v = "x"
run { printf '<%s>' --$v }
println()
E

# text that reads as a number + a number is an error (a literal on the left too); regex replacement text with $ or \; glob ** and braces; empty re
t text-plus-number "'+' joins the text \"8\" with 1, giving \"81\"; for the sum, if it fits, write s.toInt() + n; to join write \"\$s\$n\" or s + n.toString() '+' joins the text \"8\" with 1, giving \"81\"; for the sum, if it fits, write s.toInt() + n; to join write \"\$s\$n\" or s + n.toString() v2 9 88 a8 81 34/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val n = run { echo 8 }
t { n + 1 }
t { "8" + 1 }
t { "v" + 2 }
t { n.toInt() + 1 }
t { "$n$n" }
t { "a" + n }
t { n + "1" }
t { run { echo 3 } + run { echo 4 } }
E
# "10" + 5 and the same text named follow one rule; each rewrite the
# messages name works when pasted with s and n (or x) bound to the operands
t plus-literal-named "same same 15 105 105 15 1005 10.5 3001/3 101/3 anull a nulla a 1/3a 0.5…a qty=5 x1/0" <<'E'
fun m(f) = try { f(); "ok" } catch (e) { e.message }
println(if (m { "10" + 5 } == m { val s = "10"; s + 5 }) "same" else "differs", if (m { " 10 " + 5 } == m { val s = " 10 "; s + 5 }) "same" else "differs")
var s = "10"
val n = 5
println(s.toInt() + n, "$s$n", s + n.toString())
s = " 10 "
println(s.trim().toInt() + n)
s = "1e3"
println(s.toRational() + n, "10".toInt() + 0.5.toDouble())
println(("1e3".toRational() + 1 / 3).toString(), "10" + (1 / 3).toString())
val x = null
println("a" + x.toString(), "a" + (x ?: ""), x.toString() + "a", (x ?: "") + "a")
val q = 1 / 3
println(q.toString() + "a", "${1 / 2}…" + "a", "qty=" + 5, "x" + 1)
E
t plus-advice "s:2: '+' joins the text \"10\" with 5, giving \"105\"; for the sum, if it fits, write s.toInt() + n; to join write \"\$s\$n\" or s + n.toString() s:4: '+' joins the text \" 10 \" with 5, giving \" 10 5\"; for the sum, if it fits, write s.trim().toInt() + n; to join write \"\$s\$n\" or s + n.toString() s:6: '+' between the text \"1e3\" and 1/3, a fraction with no decimal form: for the sum, if it fits, write s.toRational() + n; to join write s + n.toString() s:7: '+' joins text with null; to show the word null write s + x.toString(), if nothing is meant s + (x ?: \"\") s:8: '+' cannot join null and a string; to show the word null write x.toString() + s, if nothing is meant (x ?: \"\") + s s:9: '+' cannot join a rational and a string; to join in this order write x.toString() + s/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
t { println("10" + 5) }
val s = " 10 "
t { println(s + 5) }
val n = 1 / 3
t { println("1e3" + n) }
t { println("a" + null) }
t { val x = null; println(x + "a") }
t { println(n + "a") }
E
# text that reads as a number too large or small to keep exactly is still a number to '+' and '=='
# ("1e20" + 1 gave "1e201" while "1e18" + 1 was the error), and the advice is a Double's; text that
# toRational and toDouble refuse joins (0x10, 1_000, 1/0, ., 1e)
t plus-big-text "s:3: '+' joins the text \"1e20\" with 1, giving \"1e201\"; for an approximate sum write s.toDouble() + n; to join write \"\$s\$n\" or s + n.toString() s:4: '+' joins the text \"9223372036854775808\" with 1, giving \"92233720368547758081\"; for an approximate sum write s.toDouble() + n; to join write \"\$s\$n\" or s + n.toString() s:5: '+' joins the text \"1e400\" with 1, giving \"1e4001\"; for an approximate sum write s.toDouble() + n; to join write \"\$s\$n\" or s + n.toString() s:6: '+' joins the text \"99999999999999999999/3\" with 1, giving \"99999999999999999999/31\"; to join write \"\$s\$n\" or s + n.toString() s:7: '+' cannot join an integer and a string; to join in this order write x.toString() + s or \"\$x\$s\"; for an approximate sum write x + s.toDouble() s:8: '==' compares the text \"1e-400\" with the number 0, which are never equal in dialectsh script (text is not read as a number): for the number write s.toDouble() (approximate), for the text n.toString() 0x101 1_0001 1/01 .1 1e1 1e+20 9.223372036854776e+18/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
fun big(s) = s
t { println(big("1e20") + 1) }
t { println(big("9223372036854775808") + 1) }
t { println("1e400" + 1) }
t { println(big("99999999999999999999/3") + 1) }
t { println(1 + big("1e20")) }
t { println(big("1e-400") == 0) }
println(big("0x10") + 1, big("1_000") + 1, big("1/0") + 1, big(".") + 1, big("1e") + 1)
println(big("1e20").toDouble() + 1, big("9223372036854775808").toDouble() + 1)
E
# a run of zeros inside the digits is skipped once from the end, not retried at each start (40000 zeros took 3.3 s)
printf 'val s = "1" + "0".repeat(200000) + "1"\nprintln(try { s + 1 } catch (e) { "E" }, try { s == 1 } catch (e) { "E" }, try { s.toRational() } catch (e) { "no" })\n' > zeros.dsh
got=$(timeout 2 "$D" zeros.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "E E no /0" ]; then echo "ok zeros-linear"; else echo "BAD zeros-linear: $(printf %s "$got" | cut -c1-200)"; bad=1; fi
# a stored lambda carries the shape map { } sees inline (an empty table keeps its CSV
# header); -0.0 keeps its sign in a table cell as parseJson keeps it; a JSON number past the exact range is the same
# Double from parseJson and the table reader; abs(-0.0) is 0.0; removeIf whose predicate changes the size is an
# error, not a lost element; the advice literal 9223372036854775808.0.toDouble() compiles; decimal(17, "up") of 1.25e-17
t lua-shapes-numbers "\"b\\n\" \"b\\n\" [a] [[b: 1], [b: 2]] [b: 3] {\"x\":-0.0} {\"x\":-0.0} [{\"x\":-0.0}] true 1.0000000000000002e+20 1.0000000000000002e+20 -0.0 -0.0 true 0.1 [1.0000000000000002e+20, 1.2345678901234567e-30, 1e+300] 0.0 Infinity 2.5 removeIf: the lambda added or removed elements of the list while removeIf went through it; change a copy, or collect the changes and apply them after [1, 2, 3, 4] 9.223372036854776e+18 0.00000000000000002 0.00000000000000001/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
fun empty() { return ["{\"a\":1}"].asSequence().jsonLinesStream().filter { false } }
val f = { [b: it.a] }
val g = { r -> r }
println(empty().map { [b: it.a] }.toTable().toCsv().toJson(), empty().map(f).toTable().toCsv().toJson(), empty().map(g).toTable().columns(), [1, 2].map { [b: it] }, f([a: 3]))
val z = "{\"x\":-0.0}"
println(z.parseJson().toJson(), [z].asSequence().jsonLinesStream().toTable().toJsonLines().trim(), [z].asSequence().jsonLinesStream().toList().toJson())
val w = "{\"id\":1.0000000000000001e20,\"z\":-0.0,\"r\":0.1}"
val pj = w.parseJson()
val tr = [w].asSequence().jsonLinesStream().toTable()[0]
println(pj.id == tr.id, pj.id, tr.id, pj.z, tr.z, pj.r == tr.r, tr.r)
println("[1.0000000000000002e20, 1.2345678901234567e-30, 1e300]".parseJson())
println(abs(-0.0.toDouble()), pow(abs(-0.0.toDouble()), -1), abs(-2.5.toDouble()))
val xs = [1, 2, 3]
t { xs.removeIf { if (it == 2) xs.add(4); false } }
println(xs)
println(9223372036854775808.0.toDouble(), 1.25e-17.toDouble().decimal(17, "up"), 1.25e-17.toDouble().decimal(17, "down"))
E
# tb NAME WANT: t, then t again at level 3 (--untrusted=3), the same WANT
printf '#!/bin/sh\nexec "%s" --untrusted=3 "$@"\n' "$D" > d3; chmod +x d3
tb() { tbn=$1 tbw=$2; shift 2; cat > tb.dsh; t "$tbn" "$tbw" "$@" < tb.dsh; tbd=$D; D=$T/d3; t "$tbn/3" "$tbw" "$@" < tb.dsh; D=$tbd; }
# a one-parameter function behind a declared type, a hoisted stub or a forward
# definition gets a map's entry as written inline (a two-parameter function is the control), and keeps a table
# map's shape; a function with more parameters than its declared type is refused where it is bound; defaults count as given
tb typed-fn-entry "[a, b] [a, b] [b: 2] 1 [a, b] [p:a, p:b] [a, b] [true, true] [true, true] [true, true] [true, true] [a: 1, b: 2] 2 [a: true, b: true] [key: a, value: 1] [key: b, value: 2] [1, 2] [a, b] [[key: a, value: 1], [key: b, value: 2]] [a, b] [a, b] [a, b] [a!, b!] k! 5 val bad is declared (Any) -> Any, but its value is a function of 2 parameters, and the type gives one; declare the type with 2, or give the function one: { x -> … } val one is declared (Any) -> Any, but its value is a function of 2 parameters, and the type gives one; declare the type with 2, or give the function one: { x -> … } val none is declared () -> Any, but its value is a function of one parameter, and the type gives none; declare the type with one, or give the function none: { … } \"b\\n\" [[b: 1]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val m = [a: 1, b: 2]
val f1: (Map) -> String = { it.key }
val f2: (Map) -> String = { e -> e.key }
val f3: (Map) -> Boolean = { it.value > 1 }
println(m.map(f1), m.map(f2), m.filter(f3), m.count(f3))
data class Box(val f: (Map) -> String)
println(m.map(Box({ it.key }).f))
val prefix = "p:"
fun keyOf(e) = prefix + e.key
println(m.map(keyOf))
fun go() { fun a(e) = b(e); fun b(e) = e.key; return m.map(b) }
println(go())
val f = { it is Map }
val g: (Any) -> Boolean = f
println(m.map(f), m.map(g), m.map { g(it) }, m.entries.map(g))
println(m.filter(g), m.count(g), m.mapValues(g))
val p: (Any) -> Boolean = { println(it); it is Map }
m.forEach(p)
val g2: (Any, Any) -> Any = { k, v -> v }
println(m.map(g2))
fun app(h: (Map) -> String) = m.map(h)
println(app { it.key })
val id: (Any) -> Any = { it }
println(m.map(id))
fun mk(): (Map) -> String = { it.key }
println(m.map(mk()))
val fs: List<(Map) -> String> = [{ it.key }]
println(m.map(fs[0]))
val n: ((Map) -> String)? = { it.key }
println(m.map(n!!))
fun dflt(e, s = "!") = e.key + s
val d: (Map) -> String = dflt
println(m.map(d), d([key: "k"]))
val five: () -> Int = { 5 }
println(five())
t { val bad: (Any) -> Any = { a, b -> b }; bad }
t { val two: (Any, Any) -> Any = { a, b -> b }; val one: (Any) -> Any = two; one }
t { val none: () -> Any = { a -> a }; none }
fun empty() { return ["{\"a\":1}"].asSequence().jsonLinesStream().filter { false } }
val shp: (Any) -> Any = { [b: it.a] }
println(empty().map(shp).toTable().toCsv().toJson(), [[a: 1]].map(shp))
E
# a lambda that adds or removes elements of the list or map a method goes through is an error at once (L1-L5;
# a removal and an insertion together too); L3, a predicate that throws, leaves the list as it was
tb list-callback-changes "removeIf: the lambda added or removed elements of the list while removeIf went through it; change a copy, or collect the changes and apply them after removeIf: the lambda added or removed elements of the list while removeIf went through it; change a copy, or collect the changes and apply them after [1, 2, 3] removeAll: the lambda added or removed elements of the list while removeAll went through it; change a copy, or collect the changes and apply them after retainAll: the lambda added or removed elements of the list while retainAll went through it; change a copy, or collect the changes and apply them after sortBy: the lambda added or removed elements of the list while it was being sorted; sort a copy (sortedBy, sortedWith) map: the lambda added or removed elements of the list while map went through it; change a copy, or collect the changes and apply them after filter: the lambda added or removed elements of the list while filter went through it; change a copy, or collect the changes and apply them after count: the lambda added or removed elements of the list while count went through it; change a copy, or collect the changes and apply them after map: the lambda added or removed elements of the map while map went through it; change a copy, or collect the changes and apply them after [2, 4, 6] [2, 3] 2 true true true 2 [[2, 3], [1]] 3 6 true [1, 3] [1, 2, 3]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val l1 = [1, 2, 3]
t { l1.removeIf { if (it == 1) l1.clear(); false } }
val l2 = [1, 2, 3]
t { l2.removeIf { if (it == 2) { l2.removeAt(0); l2.add(4) }; it == 2 } }
val l3 = [1, 2, 3]
try { l3.removeIf { if (it == 3) throw "stop"; it == 1 } } catch (e) { println(l3) }
val l4 = [1, 2, 3]
t { l4.removeAll { if (it == 1) l4.clear(); false } }
val l5 = [1, 2, 3]
t { l5.retainAll { if (it == 1) l5.clear(); true } }
val s = [3, 1, 2]
t { s.sortBy { if (it == 1) { s.removeAt(0); s.add(9) }; it } }
val a = [1, 2, 3]
t { a.map { if (it == 1) a.clear(); it } }
val b = [1, 2, 3]
t { b.filter { if (it == 1) b.clear(); true } }
val c = [1, 2, 3]
t { c.count { if (it == 2) { c.removeAt(0); c.add(7) }; true } }
val m = [a: 1, b: 2]
t { m.map { k, v -> m.remove("b"); k } }
val x = [1, 2, 3]
val o = []
x.forEach { o.add(it) }
println(x.map { it * 2 }, x.filter { it > 1 }, x.count { it > 1 }, x.any { it > 2 }, x.all { it > 0 }, x.none { it > 5 }, x.find { it == 2 }, x.partition { it > 1 }, x.maxBy { it }, x.fold(0) { p, q -> p + q }, x.removeIf { it == 2 }, x, o)
E
# joinToString's transform and a Sequence over a list may not add or remove elements of the
# list (a removal and an insertion together too); a local fun named before its definition has its parameters for a
# declared function type and a map's method already; a float cell "-0.0" or "-0" keeps its sign; a quoted number in
# an XML selector's order is read by the number grammar ("2e0" as "2")
tb lua-list-changes "joinToString: the lambda added or removed elements of the list while joinToString went through it; change a copy, or collect the changes and apply them after joinToString: the lambda added or removed elements of the list while joinToString went through it; change a copy, or collect the changes and apply them after joinToString: the lambda added or removed elements of the list while joinToString went through it; change a copy, or collect the changes and apply them after the list changed while a Sequence over it was read (an element added or removed), so an element would be skipped or seen twice; read a copy: l.toList().asSequence() the list changed while a Sequence over it was read (an element added or removed), so an element would be skipped or seen twice; read a copy: l.toList().asSequence() the value of getb is declared (Any) -> Any, but its value is a function of 2 parameters, and the type gives one; declare the type with 2, or give the function one: { x -> … } [k=1] [[[key: k, value: 1], 2]] 1, 2 1, 2 -0.0 -0.0 0 {\"x\":-0.0} sel ..t[? it.@v < \"2e0\"]: '<' between XML text and the string \"2e0\" compares text (\"10.0\" < \"2\"); compare with a number: write 2e0 without quotes sel ..t[? it.@v < \"2.5E+0\"]: '<' between XML text and the string \"2.5E+0\" compares text (\"10.0\" < \"2\"); compare with a number: write 2.5E+0 without quotes 0 1/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val a = [1, 2, 3]
t { a.joinToString(",") { if (it == 1) a.removeAt(0); it.toString() } }
val b = [1, 2, 3]
t { b.joinToString { if (it == 1) b.clear(); it.toString() } }
val c = [1, 2, 3]
t { c.joinToString { if (it == 3) c.add(4); it.toString() } }
val d = [1, 2, 3]
t { d.asSequence().map { if (it == 1) { d.removeAt(2); d.add(9) }; it }.toList() }
val e = [1, 2, 3]
t { e.asSequence().joinToString { if (it == 3) { e.removeAt(0); e.add(9) }; it.toString() } }
fun go() { fun getb(): (Any) -> Any = b; val g = getb(); fun b(x, y) = [x, y]; return [k: 1].map(g) }
t { go() }
fun go1() { fun getb() = b; val g = getb(); fun b(x) = x.key + "=" + x.value; return [k: 1].map(g) }
fun go2() { fun getb(): (Any) -> Any = b; val g = getb(); fun b(x, y = 2) = [x, y]; return [k: 1].map(g) }
println(go1(), go2(), [1, 2].joinToString { it.toString() }, [1, 2].asSequence().joinToString())
val v = Table.fromCsv("x\n-0.0\n-0\n0\n", types = [x: "float"])
println(v[0].x, v[1].x, v[2].x, [x: v[0].x].toJson())
val doc = "<r><t v=\"10\"/></r>".parseXml()
t { sel { ..t[? it.@v < "2e0"] }.findAll(doc).size }
t { sel { ..t[? it.@v < "2.5E+0"] }.findAll(doc).size }
println(sel { ..t[? it.@v < 2e0] }.findAll(doc).size, sel { ..t[? it.@v < "x2"] }.findAll(doc).size)
E
# decimal(n, mode) rounds the shortest digits of a Double for every mode, so only the result must fit
tb decimal-modes "0.000333333333333333 0.000333333333333333 0.000333333333333333 0.00033333333333333 0.000333333333333334 0.000000000000000001 0 0 -0.000000000000000001 0 0.12 0.13 -0.12 0.14 0.13 1 -1 10 0 2 4 decimal: 1e+300 rounded to 2 places is too large to keep exactly; for text write \"%.2f\".format(x)/0" <<'E'
val x = 1.toDouble() / 3000
println(x.decimal(18), x.decimal(18, "half-up"), x.decimal(18, "floor"), x.decimal(17, "half-even"), x.decimal(18, "up"))
val y = 1e-25.toDouble()
println(y.decimal(18, "up"), y.decimal(18, "down"), y.decimal(18, "half-up"), (-y).decimal(18, "floor"), (-y).decimal(18, "ceiling"))
val h = 0.125.toDouble()
println(h.decimal(2, "half-even"), h.decimal(2, "half-up"), (-h).decimal(2, "half-even"), 0.135.toDouble().decimal(2, "half-even"), 0.1251.toDouble().decimal(2, "half-even"))
println(0.999.toDouble().decimal(2, "up"), (-0.999).toDouble().decimal(2, "floor"), 9.995.toDouble().decimal(2, "ceiling"), (-0.001).toDouble().decimal(2, "ceiling"), 2.5.toDouble().decimal(0, "half-even"), 3.5.toDouble().decimal(0, "half-even"))
println(try { 1e300.toDouble().decimal(2, "floor") } catch (e) { e.message })
E
# items 8, 9: one number grammar for text (sign, digits, one .digits, an exponent with a digit, a/b); the advice names
# a conversion that reads the text; a fraction with no decimal form is not "joined"
tb number-text-messages "'1+2' is not a number (12, -0.5, 1e-3 or 2/3) '1.2.3' is not a number (12, -0.5, 1e-3 or 2/3) '1e' is not a number (12, -0.5, 1e-3 or 2/3) '1/0' is not a number: its denominator is 0 '99999999999999999999/3' is too large for an exact fraction (dialectsh's numbers keep a numerator and a denominator of 64 bits each) '1e20' is not a number that fits exactly in 64 bits; for an approximate value s.toDouble() '1_000' is not a number (no _ in text) 1.5 1 '+' between the text \"10\" and 1/3, a fraction with no decimal form: for the sum, if it fits, write s.toInt() + n; to join write s + n.toString() '+' joins the text \"10\" with 0.25, giving \"100.25\"; for the sum, if it fits, write s.toInt() + n; to join write \"\$s\$n\" or s + n.toString() a map has no method 'none'; dialectsh script says entries.none { }/0" <<'E'
for (s in ["1+2", "1.2.3", "1e", "1/0", "99999999999999999999/3", "1e20", "1_000", " 1.5 ", "1."]) println(try { s.toRational() } catch (e) { e.message })
println(try { "10" + (1 / 3) } catch (e) { e.message })
println(try { "10" + (1 / 4) } catch (e) { e.message })
println(try { [a: 1].none { true } } catch (e) { e.message })
E
tb eq-text-hint-double "s:1: '==' compares text with a number, which are never equal in dialectsh script (text is not read as a number): for the number write s.toDouble() (approximate), for the text n.toString() [D2]/2" <<'E'
println("1e20" == 1)
E
tb eq-text-hint-trim "s:1: '==' compares text with a number, which are never equal in dialectsh script (text is not read as a number): for the number write s.trim().toInt(), for the text n.toString() [D2]/2" <<'E'
println(" 10 " == 1)
E
tb eq-text-not-number "false false/0" <<'E'
println("1/0" == 1, "1+2" == 1)
E
# items 5, 9: a long run of zeros inside a number (M.dnorm) and a long zone-like tail (toEpoch) are read once: each took
# seconds at 50000 digits, 50 s together; both levels, well inside 5 s
cat > lin.dsh <<'E'
val n = "1." + "0".repeat(50000) + "1"
fun t(f) = try { f(); "value" } catch (e) { "E" }
println(t { "[$n]".parseJson() }, t { "x: $n".parseYaml() }, t { "{\"x\":$n}".parseJsonLines() }, t { Table.fromJsonLines("{\"x\":$n}") }, t { n.toRational() })
println(t { ("2020-01-01 01+" + "1".repeat(50000) + "X").toEpoch() })
E
for lv in "" --untrusted=3; do got=$(timeout 5 "$D" $lv lin.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "E E E E E E /0" ]; then echo "ok zeros-inside-linear$lv"; else echo "BAD zeros-inside-linear$lv: $(printf %s "$got" | cut -c1-200)"; bad=1; fi; done
# text with a long run of digits is read once, not repartitioned (a pattern with three optional digit runs took cubic
# time: 1600 digits and an X took 11 s): 100 KB of digits and an X, literal and named, plus 1, toRational and ==,
# well inside 2 s
z=$(printf '%0100000d' 0)
printf 'println(("%sX" + 1).length)\nval s = "%sX"\nprintln((s + 1).length, s == 5, s in [1], try { s.toRational() } catch (e) { "no" })\nprintln("%s1".toRational() == 1)\n' "$z" "$z" "${z%0}" > big.dsh
got=$(timeout 2 "$D" big.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "100002 100002 false false no true /0" ]; then echo "ok digits-linear"; else echo "BAD digits-linear: $(printf %s "$got" | cut -c1-200)"; bad=1; fi
# the same in the other readers of number text, each split once instead of by optional digit runs (20 KB of
# digits and an X took 1-6 s each, 40 KB here): nu's into duration (a number, a term) and from csv (the store's
# reader, and the list reader after a repeated header), bash's read -t and TMOUT, and a number in a sel query
printf '%040000d' 0 > z.txt
printf '%s\n' 'let z = (open --raw z.txt)' 'print (try { $"($z)X" | into duration } catch { "no" }) (try { $"($z).5.5sec" | into duration } catch { "no" })' \
  'print ($"a\n($z)X\n" | from csv | get a.0 | str length) ($"a,a\nx,($z)X\n" | from csv | get a.0 | str length)' > big.nu
printf 'println(sel { .[? it == 1%se] })\n' "$(cat z.txt)" > bigsel.dsh
got=$(z=$(cat z.txt)X; timeout 2 "$D" --dialect nu big.nu </dev/null 2>&1; echo "/$?"
  timeout 2 "$D" --dialect bash -c 'read -t "$1" x; echo $?; TMOUT=$1; read x <<< hi; echo $x' bash "$z" </dev/null 2>&1 | sed 's/^.*read: 0*X:/read: 0X:/'; echo "/$?"
  timeout 2 "$D" bigsel.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "no no 40001 40001 /0 read: 0X: invalid timeout specification 1 hi /0 bigsel.dsh:1: sel: a JSON number expected [D1] /2" ]; then echo "ok digits-linear-readers"; else echo "BAD digits-linear-readers: $(printf %s "$got" | cut -c1-300)"; bad=1; fi
t regex-replace-text "a!b cost: \$5 replace(re, text) puts the text in as it is, but Kotlin (and sed) would read '\$1' in it as a group; for a group write a lambda: replace(re) { it.groups[1] }; for the text as it is, give it from a lambda: replace(re) { text } xb/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "ab".replace(re { (a) }) { it.groups[1] + "!" } }
val price = "\$5"
t { "cost: X".replace(re { X }) { price } }
t { "ab".replace(re { (a) }, "\$1") }
t { "ab".replace(re { a }, "x") }
E
t glob-refusals "[] glob: no brace expansion; join two globs: glob(\"*.png\") + glob(\"*.jpg\"); a literal brace is \\{ [a{x,y}.txt] [a{x,y}.txt]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
run { touch "a{x,y}.txt" }
t { glob("g/**/*.png") }
t { glob("*.{png,jpg}") }
t { glob("a\\{x,y}.txt") }
t { glob("a[{]x,y}.txt") }
E
t re-empty "s:1: re { } is empty, which matches between every two characters; the blanks at its ends are not part of it: a space is [ ] or \\x20/1" <<'E'
val r = re { }
E
# sh's habits outside a command, and a grep that found nothing
t sh-habits-hints "s:1: \${x:-default} is x ?: default in dialectsh script (env.NAME ?: default for the environment) [D2]/2" <<'E'
val s = ${SRC:-/tmp}
E
t grep-none-hint "s:1: grep: exit status 1 (grep found no line: .ok() tests for one, .allow([grep: 1]) takes none as success)/1" <<'E'
val n = run { grep -c zzz /dev/null }
E
t watch-value "s:3: the watch body's value decides: false stops watching, true or nothing goes on; it gave 5 (end the body with a Boolean, or a statement) s:2: the job 'sh' was still running and is ended, as the script ends/1" <<'E'
run { mkdir -p wsrc; touch wsrc/a.txt }
val j = run { sh -c "sleep 0.5; touch wsrc/b.txt" }.start()
watch(["wsrc/*.txt"]) { 5 }
E
t return-label-hint "s:1: dialectsh script has no labels (return@name): a lambda's value is its last expression; leave it early with if/else; return leaves the enclosing fun [D2]/2" <<'E'
val f = { x: Int -> if (x > 0) return@f 1; 2 }
E

# design note item 7: isDone, waitAny, a started job's timeout, stdin
t job-pool "false false b ok c: sleep: timed out after 0.4 s a ok true waitAny: element 1 is an integer, not a job (val j = run { … }.start()) isDone() on a detached job: nobody watches it any more/0" <<'E'
val t0 = now()
val a = run { sleep 0.6 }.start()
val b = run { sleep 0.2 }.start()
val c = run { sleep 5 }.timeout(0.4).start()
println(a.isDone(), b.isDone())
val pool = [a, b, c]
while (pool.isNotEmpty()) {
  val j = waitAny(pool)
  pool.remove(j)
  val name = if (j === a) "a" else if (j === b) "b" else "c"
  try { j.wait(); println("$name ok") } catch (e) { println("$name: ${e.message}") }
}
println(now() - t0 < 1)
try { waitAny([1]) } catch (e) { println(e.message) }
val d = run { sleep 0.1 }.start()
d.detach()
try { d.isDone() } catch (e) { println(e.message) }
E
t job-timeout-detach "s:2: a job with .timeout cannot be detached: nobody would end it; put the timeout command in the block: run { timeout 3 cmd }.start().detach() s:1: the job 'sleep' was still running and is ended, as the script ends/1" <<'E'
val j = run { sleep 1 }.timeout(0.2).start()
j.detach()
E
# probe 2: result() of a captured job that ran out of time raises the Timeout, as .timeout(s).result() does
t job-timeout-result "sh: timed out after 0.2 s timeout sleep: timed out after 0.2 s/0" <<'E'
val j = run { sh -c "echo hi; sleep 3" }.timeout(0.2).capture().start()
try { println(j.result()) } catch (e: Timeout) { println(e.message, e.why) }
try { println(run { sleep 3 }.timeout(0.2).result()) } catch (e: Timeout) { println(e.message) }
E
# stdin: the script's own input, read as it comes (CRLF ends a line), then the rest is empty
cat > si.dsh <<'E'
var n = 0
for (line in stdin) { n += 1; print("[$line]") }
println(n, stdin.text().length, stdin.lines())
E
got=$(printf 'a\r\nb\nc' | timeout 15 "$D" si.dsh 2>&1 | tr '\n' ' ')
if [ "$got" = "[a][b][c]3 0 [] " ]; then echo "ok stdin"; else echo "BAD stdin: got '$got'"; bad=1; fi
printf 'name\nage\n\n' > si.in
cat > si.dsh <<'E'
for (line in stdin) { if (line.isEmpty()) break }
println(stdin.readLine()?.toJson())
E
got=$(timeout 15 "$D" si.dsh < si.in 2>&1)
if [ "$got" = null ]; then echo "ok stdin-break-eof"; else echo "BAD stdin-break-eof: got '$got'"; bad=1; fi
printf 'header\r\na\nb\n' > si.in
cat > si.dsh <<'E'
for (line in stdin) { print(line + " "); break }
println(run { wc -l }.toInt(), stdin.lines())
E
got=$(timeout 15 "$D" si.dsh < si.in 2>&1)
if [ "$got" = "header 2 []" ]; then echo "ok stdin-break-command"; else echo "BAD stdin-break-command: got '$got'"; bad=1; fi
printf 'println(stdin.text() + "|")\n' > si.dsh
got=$(printf 'x\ny\n\n' | timeout 15 "$D" si.dsh 2>&1 | tr '\n' ' ')
if [ "$got" = "x y| " ]; then echo "ok stdin-text"; else echo "BAD stdin-text: got '$got'"; bad=1; fi

# a JSON integer past 64 bits is an error (it was a rounded Double); parse errors name line and column
t json-bigint "parseJson: line 1, column 8: the integer 9300000000000000001 does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); as a Double it would be rounded. Best quote the id where the JSON is made; or quote it first: s.replace(re { ([:\\[,]\\s*)(-?\\d{19,})(?=\\s*[,\\]}]) }) { it.groups[1] + \"\\\"\" + it.groups[2] + \"\\\"\" } [x: 9223372036854775807, y: -9223372036854775808, w: 4611686018427387904, z: 1e+19] parseJson: line 3, column 8: unexpected '}' {\"id\": \"5000000000000000001\", \"n\": [ \"-9300000000000000000\", 1, 1000000000000000000.5 ]}/0" <<'E'
try { """{"id": 9300000000000000001}""".parseJson() } catch (e) { println(e.message) }
println("""{"x": 9223372036854775807, "y": -9223372036854775808, "w": 4611686018427387904, "z": 1e19}""".parseJson())
try { "{\n  \"a\": 1,\n  \"b\": }".parseJson() } catch (e) { println(e.message) }
val s = """{"id": 5000000000000000001, "n": [ -9300000000000000000, 1, 1000000000000000000.5 ]}"""
println(s.replace(re { ([:\[,]\s*)(-?\d{19,})(?=\s*[,\]}]) }) { it.groups[1] + "\"" + it.groups[2] + "\"" })
E
# RFC 8259's number grammar in both JSON readers: no leading zero, a digit after '.' and in an exponent
t json-number-grammar "parseJson: line 1, column 2: JSON numbers have no leading zero parseJson: line 1, column 2: a JSON number needs a digit after '.' parseJson: line 1, column 2: a JSON number needs a digit after '.' parseJson: line 1, column 1: a JSON number needs a digit in its exponent parseJson: line 1, column 1: a JSON number expected [-0.0, 100, 0, 0, 0.0005]/0" <<'E'
for (s in ["[01]", "[1.]", "[1.e2]", "1e", "-", "[-0.0, 1E+2, 0, -0, 0.5e-3]"]) {
  try { println(s.parseJson()) } catch (e) { println(e.message) }
}
E
t json-block-grammar "s:1: a JSON number needs a digit after '.' [J2]/2" <<'E'
println(json { [1., 2] })
E
t json-block-exponent "s:1: a JSON number needs a digit in its exponent [J2]/2" <<'E'
println(json { [1e, 2] })
E
t json-block-bigint "s:1: the integer -12345678901234567890 does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); for an approximate value write a Double: -12345678901234567890.0 [J2]/2" <<'E'
println(json { [1, -12345678901234567890] })
E
t null-plus-hint "'+' cannot join null and an integer; a missing map key reads null: m[k] = (m[k] ?: 0) + 1, or m.getOrDefault(k, 0) s:4: a list has no method 'indexOfFirst'; dialectsh script says indices.firstOrNull { pred(xs[it]) } ?: -1/1" <<'E'
val m = [:]
try { m["k"] += 1 } catch (e) { println(e.message) }
val xs = [3, 4]
xs.indexOfFirst { it > 3 }
E
# Unicode case as Kotlin (full mappings, final sigma); a stray byte stays; the D2 character is whole
t case-unicode "über straße é|ÜBER STRASSE É|SS FI ʼN|οδος σας σ ασ'β|2|ABCxyz/0" <<'E'
println("ÜBER Straße É".lowercase() + "|" + "über straße é".uppercase() + "|" + "ß ﬁ ŉ".uppercase() + "|" + "ΟΔΟΣ ΣΑΣ Σ ΑΣ'Β".lowercase() + "|" + "İ".lowercase().length + "|" + "abc".uppercase() + "XyZ".lowercase())
E
t case-stray "[97, 255, 195, 169, 195] [65, 255, 195, 137, 195]/0" <<'E'
val s = run { printf "a\\377é\\303" }.text()
println(s.bytes(), s.uppercase().bytes())
E
t case-count "[über: 3]/0" <<'E'
println(["über", "Über", "ÜBER"].groupBy { it.lowercase() }.mapValues { k, v -> v.size })
E
t d2-utf8 "s:1: unexpected character 'Ä': names are ASCII letters, digits and _; write text in quotes (a map key as [\"Ä\": …]) [D2]/2" <<'E'
val fold = [Ä: "ä"]
E
# format refuses text for a number directive; Kotlin's whitespace in trim/isBlank; 1 vs "1" map keys; JSON past a Double
t format-text-num "s:1: format: value 1 is a string; %d needs a number: convert it first (x.toInt(), x.toRational(), x.toDouble())/1" <<'E'
println("%d".format(" 7 "))
E
t format-text-s "a|    3|x/0" <<'E'
println("%s|%5s|%s".format("a", 3, "x"))
E
t trim-unicode "1 true x 1 0 2 true false/0" <<'E'
println(" x ".trim().length, " 　".isBlank(), " x ".trim(), "x ".trimEnd().length, "  ".trimStart().length, "\u0085x".trim().length, " ".isNullOrBlank(), " é".isBlank())
E
t map-twin-num "warn null false s:3: the map has the key \"1\" (text), not 1 (a number); look it up as k.toString()/1" <<'E'
val codes = "{\"0\": \"ok\", \"1\": \"warn\"}".parseJson()
println(codes["1"], codes[2], codes.containsKey(5))
println(codes[1])
E
t map-twin-text "a 0 s:3: the map has the key 1 (a number), not \"1\" (text); look it up as k.toInt()/1" <<'E'
val m = [1: "a"]
println(m[1], m.getOrDefault("x", 0))
println("1" in m)
E
t json-past-double "s:1: parseJson: line 1, column 2: the number 1e400 is past the range of a Double (about 1.8e308); it would be Infinity/1" <<'E'
println("[1e400]".parseJson())
E
t json-block-past-double "s:1: the number 2e999 is past the range of a Double (about 1.8e308) [J2]/2" <<'E'
println(json { [2e999] })
E
t json-block-dollar "s:2: a JSON value expected; a dialectsh script value goes in as \${name} [J2]/2" <<'E'
val name = "x"
println(json { {"name": $name} })
E
t js-arrow "s:1: dialectsh script has no '=>': a lambda is { x -> x * 2 }, a function fun f(x) = x * 2 [D2]/2" <<'E'
val f = (x) => x * 2
E
t js-let "s:1: dialectsh script has no 'let': write val x = … (var when it changes) [D2]/2" <<'E'
let x = 1
E
t js-function "s:1: dialectsh script has no 'function': write fun f(…) { … } [D2]/2" <<'E'
function f() {}
E
t js-nullish "s:2: dialectsh script writes '??' as '?:': x ?: default [D2]/2" <<'E'
val x = null
println(x ?? 1)
E
t js-names "s:2: a list has no method 'push'; dialectsh script says add(x)/1" <<'E'
val l = [1]
l.push(2)
E
t js-parseint "s:1: unknown name 'parseInt'; write s.toInt() (digits and a sign only) [D5]/2" <<'E'
println(parseInt("1"))
E
t env-fraction "s:1: 2.5 has a fraction part, so it is not an environment value (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()/1" <<'E'
env.X = 2.5
E
# ranges hold integers; a collection changing size in its own loop; format's extra values; hints
t range-in-int "true true false false true/0" <<'E'
println(30 in 0..50, 2.0 in 0..5, null in 1..3, 7 in 0..10 step 2, (0..2000000000).contains(5))
E
t range-in-fraction "s:3: 'in' a range: 3000/97 is not an integer, and a range holds integers only; compare the bounds (x >= a && x <= b), or round first: x.roundToInt()/1" <<'E'
val p = 3000/97
val r = when (p) {
  in 0..49 -> "ok"
  else -> "crit"
}
E
t range-in-text "s:1: 'in' a range: a range holds integers, not a string; read the number first: x.toInt()/1" <<'E'
println("1500" in 1000..60000)
E
t range-contains-double "s:1: 'in' a range: 30.5 is not an integer, and a range holds integers only; compare the bounds (x >= a && x <= b), or round first: x.roundToInt()/1" <<'E'
println((0..50).contains(30.5.toDouble()))
E
t loop-list-shrinks "[2, 3] [9, 3] s:5: the list changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: for (x in l.toList())/1" <<'E'
val l = [2, 2, 3]
for (x in l) { if (x == 2) { l.remove(x); break } }
for (x in l) l[0] = 9
println(l.toList().let { [2, 3] }, l)
for (x in l) { if (x == 9) l.remove(x) }
E
t loop-map-shrinks "[a: 2, b: 3] s:4: the map changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: for (k in m.keys)/1" <<'E'
val m = [a: 1, b: 2]
m.forEach { k, v -> m[k] = v + 1 }
println(m)
for ((k, v) in m) { if (k == "a") m.remove(k) }
E
t loop-size-restored "true true true true true [A: 1, B: 2]/0" <<'E'
val m = [a: 1, b: 2]
try { for ((k, v) in m) { m.remove(k); m[k.uppercase()] = v } } catch (e) { println(e.message.contains("changed size")) }
try { for (e in m) { m.remove(e.key); m[e.key] = e.value } } catch (e) { println(e.message.contains("changed size")) }
try { m.forEach { k, v -> m.remove(k); m[k] = v } } catch (e) { println(e.message.contains("changed size")) }
val l = [1, 2]
try { l.forEach { l.remove(it); l.add(it) } } catch (e) { println(e.message.contains("changed size")) }
try { for (x in l) { l.clear(); l.addAll([1, 2]) } } catch (e) { println(e.message.contains("changed size")) }
val copy = [a: 1, b: 2]
for (k in copy.keys) { val v = copy.remove(k); copy[k.uppercase()] = v }
println(copy)
E
t foreach-grows "s:2: the list changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: l.toList().forEach { }/1" <<'E'
val l = [1]
l.forEach { l.add(it) }
E
t format-extra "s:1: format: 2 values for 1 directive; the rest would be dropped/1" <<'E'
println("%d items".format(1, 2))
E
t format-null "s:1: format: value 1 is null; %f needs a number/1" <<'E'
println("%5.1f".format(null))
E
t perl-hints "s:1: unknown name 'sprintf'; write \"%-20s %5d\".format(a, b) [D5]/2" <<'E'
println(sprintf("%d", 1))
E
# '_' discards; Lua-only and Go directives refused with hints; hints for durations, bitwise, split()
t discard "5 x y 1 3/0" <<'E'
val (a, _) = [1, 2]
val (b, _) = [3, 4]
for ((_, v) in [x: 5]) println(v)
[1].forEach { _ -> println("x") }
[2].forEachIndexed { _, _ -> println("y") }
println(a, b)
E
t discard-read "s:2: '_' discards a value and cannot be read; give it a name [D5]/2" <<'E'
val (a, _) = [1, 2]
println(_)
E
t format-q "s:1: format: '%q' is not a directive (Lua's quoting; for quoted text write x.toJson())/1" <<'E'
println("%q".format("a\nb"))
E
t format-i "s:1: format: '%i' is not a directive (write %d)/1" <<'E'
println("%i".format(1))
E
t format-v "s:1: format: '%+v' is not a directive (%s %d %f %x %5.2f %,d …; %% for a percent sign); %s shows any value/1" <<'E'
println("%+v".format(1))
E
t format-positional "s:1: format: positional directives (%1\$s) are not supported; give the values in order/1" <<'E'
println('%2$s %1$s'.format(1, 2))
E
t go-duration "s:1: a number cannot be followed by a letter; durations are numbers of seconds: 1.5, not 1500ms [D2]/2" <<'E'
val t = 1500ms
E
t go-bitwise "s:1: write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators [D2]/2" <<'E'
println(1 and 3)
E
t go-binary "s:2: a number cannot be followed by a letter; dialectsh script has no binary or octal literals (hex is 0x1F) [D2]/2" <<'E'
println(0x1F)
val b = 0b101
E
t split-none "s:1: split needs a separator; for runs of whitespace: s.trim().split(re { \\s+ })/1" <<'E'
println("a  b".split())
E
# Java and Kotlin syntax hints and collection operations.
t kt-destr-record "1 2 7 11 a=1 b=2 b 2 7 s:11: cannot take 3 values from a P, which has 2 fields/1" <<'E'
data class P(val x, val y)
val (x, y) = P(1, 2)
println(x, y)
for ((a, b) in [P(3, 4), P(5, 6)]) println(a + b)
val m = [b: 2, a: 1]
for ((k, v) in m.entries.sortedBy { it.key }) println("$k=$v")
val (k1, v1) = m.entries[0]
println(k1, v1)
val (q) = P(7, 8)
println(q)
val (a1, a2, a3) = P(1, 2)
E
t kt-destr-map "s:1: a for loop with 2 names needs a list, an entry or a data class value, not a map; a map's keys and values: for ((k, v) in m), or e.key and e.value of an entry/1" <<'E'
for ((k, v) in [[a: 1]]) println(k)
E
t kt-default-earlier "3 6 10 3 P(x=2, y=4) P(x=2, y=1)/0" <<'E'
val x = 10
fun f(a, b = a * 2) = a + b
fun g(x = x) = x
data class P(val x, val y = x * 2)
println(f(1), f(1, 5), g(), g(3), P(2), P(2, 1))
E
t kt-default-later "s:2: 'b' is a later parameter; a default sees only the parameters before it (as in Kotlin): put b first [D5]/2" <<'E'
val b = 5
fun h(a = b, b = 1) = a
E
t kt-entry-set "s:2: an entry is a copy: setting its value would not change the map (Kotlin's MutableEntry writes through); write m[e.key] = …/1" <<'E'
val m = [a: 1, b: 2]
m.entries.forEach { it.value = it.value * 10 }
E
t kt-sublist-copy "s:2: subList(a, b) gives a new list, so .clear() would change only that copy (in Kotlin it is a view of the list); change the list itself: xs.removeAt(i), xs[i] = …, or make a new one: xs.take(a) + xs.drop(b) [D31]/2" <<'E'
val xs = [1, 2, 3, 4]
xs.subList(0, 2).clear()
E
t kt-keys-copy "s:2: .keys gives a new list, so .remove() would change only that copy, not the map (in Kotlin it is a view of the map); change the map: m.remove(k) [D31]/2" <<'E'
val m = [a: 1]
m.keys.remove("a")
E
t kt-view-read "[1, 3] true/0" <<'E'
val xs = [3, 1]
println(xs.subList(0, 2).sorted(), [a: 1].keys.toList().add(2))
E
t kt-char-plus "s:1: 'a' is a one-character string, not a Char: dialectsh script has no Char type, so 'a' + n would join the text; for a shifted letter look it up: val abc = \"abcdefghijklmnopqrstuvwxyz\"; abc[(abc.indexOf(c) + n) % 26] [D2]/2" <<'E'
println('a' + 1)
E
t kt-char-join "ab1 ab/0" <<'E'
println('ab' + 1, 'a' + 'b')
E
t kt-char-code "s:1: a string has no property 'code'; dialectsh script says c.bytes() for the UTF-8 bytes (an ASCII character's code: c.bytes()[0]), and \"%c\".format(n) for the character of a code (dialectsh script has no Char type: a character is a one-character string)/1" <<'E'
println("a".code)
E
t kt-isdigit "s:1: a string has no method 'isDigit'; dialectsh script says c.matches(re { [0-9] }) [D22]/2" <<'E'
println("7".isDigit())
E
t kt-equals "s:2: P has no method 'equals'; dialectsh script says a == b (data class values compare by their fields)/1" <<'E'
data class P(val x)
println(P(1).equals(P(1)))
E
t fmt-c-utf8 "é b € [  a][é  ] a| é/0" <<'E'
println("%c".format(233), "%c".format(98), "%c".format(8364), "[%3c][%-3c]".format(97, 233), "%c|%2c".format("a", "é"))
E
t fmt-c-bad "s:1: format: %c needs a Unicode code point (0 to 0x10FFFF, not a surrogate), not 55296/1" <<'E'
println("%c".format(0xD800))
E
t fmt-c-str "s:1: format: %c takes one character or a code point, not a string of 2 characters/1" <<'E'
println("%c".format("ab"))
E
t kt-is-double "int exact double false false s:3: 2.5 is an exact number (a Rational: decimal literals and '/' are exact), not a Double, so 'is Double' would be false; test 'is Rational', or 'is Number' for any number (a Double comes from toDouble() and math functions)/1" <<'E'
fun kind(v) = when (v) { is Int -> "int"; is Rational -> "exact"; is Double -> "double"; else -> "other" }
println(kind(2), kind(2.5), kind(2.5.toDouble()), 3 is Double, "x" is Double)
println(2.5 is Double)
E
t kt-thrown-line "boom s:1: a string has no property 'line'; if this is a caught value: what a script throws (throw \"x\") is caught as it is, and only an error dialectsh raises is a record with message, file, line and kind (e.message works on a thrown string too)/1" <<'E'
try { throw "boom" } catch (e) { println(e.message); println(e.line) }
E
t kt-distinct-mixed "s:1: distinct() compares the text \"1\" with the number 1, which differ in dialectsh script (text is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"1\"/1" <<'E'
println([1, 1.0, "1"].distinct())
E
t kt-shl "s:1: dialectsh script has no bitwise operators (shl); for powers of two write x * pow(2, n) [D2]/2" <<'E'
println(1 shl 3)
E
t kt-fnref "s:2: dialectsh script has no function references (::f): pass a lambda, { f(it) }, or a stored one: val g = { x -> … } [D2]/2" <<'E'
fun dbl(x) = x * 2
println([1].map(::dbl))
E
t kt-lazy "s:1: dialectsh script has no delegated properties (by lazy): a val is computed once where it stands; a value made on first use is a fun, or a var that starts null [D2]/2" <<'E'
val z by lazy { 1 }
E
# Python and bash syntax hints.
t py-floordiv "s:1: '//' starts a comment in dialectsh script, so this line would end before it; for integer division write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down); for a comment here put two blanks before '//' [D2]/2" <<'E'
val pages = 7 // 2
E
t py-floordiv-eq "s:2: '//' starts a comment in dialectsh script, so this line would end before it; for integer division write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down) [D2]/2" <<'E'
var x = 9
x //= 2
E
t py-floordiv-index "s:2: '//' starts a comment in dialectsh script, so this line would end before it; for integer division write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down); a comment here goes in /* … */ or on a line of its own [D2]/2" <<'E'
val xs = [1, 2, 3]
println(xs[xs.size // 2])
E
t comment-after-code "5 3/0" <<'E'
val t = 5 // seconds
val u = 3 // see http://x.org, then more
println(t, u) // done
E
# the rule stays (spec/10); a comment that looks like a divisor passes with two blanks
t comment-divisor-like "1 2/0" <<'E'
val x = 1  // ok - maybe
val y = 2  // (todo: check)
println(x, y)
E
t sh-dsh-name "s:2: \$dir in sh { } is sh's variable (unset unless the environment has it), not the script's dir, which goes in by name: sh(dir = dir) { … \"\$dir\" … } [E25]/2" <<'E'
val dir = "/tmp/x"
sh { echo "would delete: $dir/tmp" }
E
t sh-own-names "a b \$d \$d 2/0" <<'E'
val f = 1
val d = 1
val y = 0
sh { for f in a b; do echo $f; done }
sh { echo '$d' "\$d" }
sh(f + 1) {{ y=$1; echo "${y}" }}
E
# probe 2: a quoted here-document expands nothing, so its $name is no use of the script's name; an unquoted one is
t sh-heredoc-quoted "st=\$st x q \$st \$st \$st plain/0" <<'E'
val st = "outer"
sh {{
cat <<'EOF'
st=$st x
EOF
cat <<-"EOF"
	q $st
	EOF
cat <<\EOF
$st
EOF
cat <<'EOF'; cat <<EOF2
$st
EOF
plain
EOF2
}}
E
t sh-heredoc-plain "s:6: \$st in sh { } is sh's variable (unset unless the environment has it), not the script's st, which goes in by name: sh(st = st) { … \"\$st\" … } [E25]/2" <<'E'
val st = "outer"
sh {{
cat <<'EOF'
x
EOF
echo "$st"
}}
E
t sh-heredoc-body "s:7: \$st in sh { } is sh's variable (unset unless the environment has it), not the script's st, which goes in by name: sh(st = st) { … \"\$st\" … } [E25]/2" <<'E'
val st = "outer"
sh {{
cat <<'EOF'
x
EOF
cat <<EOF
don't $st
EOF
}}
E
t line-plus "s:2: a line that starts with '+' is a new statement (as in Kotlin), so the line above ends before it: put the '+' at the end of the line above; a value on its own line is (+x) [D2]/2" <<'E'
val msg = "disk at "
  + "90%"
E
t line-minus-ok "-2 -1/0" <<'E'
val f = { x -> -x }
val y = -1
println(f(2), y)
E
t double-key "1 yes s:7: a map key cannot be the Double 0.5: it has a fraction part, and an equal exact number (the literal 0.5) would be another key; make it exact: x.decimal(n), or a string key: x.toString()/1" <<'E'
val j = "{\"ratio\": 0.5, \"n\": 3.0}".parseJson()
val seen = [:]
seen[j.n] = 1
println(seen[3])
seen[j.ratio.decimal(2)] = "yes"
println(seen[0.5])
seen[j.ratio.toDouble()] = "yes"
E
t glob-value-literal "1 1 1/0" <<'E'
run { mkdir -p "g/a[1]" g/a1 "g/s*r" }
run { touch "g/a[1]/mine.txt" g/a1/other.txt "g/s*r/x.txt" }
val d = "g/a[1]"
val s = "g/s*r"
val pat = "g/a?/*.txt"
println(glob("$d/*.txt").size, glob("${s}/*.txt").size, glob(pat).size)
E
t json-not-utf8 "{\"line\":\"é\"} s:3: toJson: the text \"caf\\xE9…\" is not UTF-8 (byte 4), and JSON text must be; convert it first: run { iconv -f latin1 -t utf-8 }.input(…)/1" <<'E'
val t = run { printf 'caf\351 x' }.text()
println([line: "é"].toJson())
println([line: t].toJson())
E
t count-value "2 s:3: count needs a function { … }: for how many are 2 write count { it == 2 }/1" <<'E'
val xs = [1, 2, 2]
println(xs.count { it == 2 })
println(xs.count(2))
E
t py-dict-literal "s:1: a map is written [a: 1] or [\"a b\": 1] in dialectsh script; { … } is a lambda [D2]/2" <<'E'
val m = {"a": 1}
E
t typed-lambda "3/0" <<'E'
val g = { a: Int, b: Int -> a + b }
println(g(1, 2))
E
t py-ceil "s:1: unknown name 'ceil'; write math.ceil(x) (exact for an exact number); x.roundToInt(\"ceiling\") gives an Int [D5]/2" <<'E'
println(ceil(2.5))
E
# Block embedding corner cases.
t re-value-x "false null ad min aa1/0" <<'E'
val user = "#"
println(re { (?x) ^ ${user} : \d+ $ }.find("anything at all") != null)
val name = "ad min"
println(re { (?x) ^ ${name} $ }.find("admin")?.value, re { (?x) ^ ${name} $ }.find("ad min")?.value)
val d = "1"
println(re { (.)\1${d} }.find("aa1")?.value)
E
t re-value-class "s:2: \${ } inside a [ ] class would be the characters \$ { … } (a class takes no value); for one of a value's characters write (?:\${a}|\${b}), or build the pattern as text: \"[…]\".toRegex() [R3]/2" <<'E'
val x = "+"
println(re { [${x}] })
E
t re-value-quoted "s:2: \${ } inside \\Q…\\E: a value is always taken as its own characters; write \${…} outside \\Q…\\E [R3]/2" <<'E'
val x = "+"
println(re { \Q${x}\E })
E
t re-value-token "s:2: a value cannot complete the token before it (\\x…, \\p…, (?…), {n}): it goes in as its own characters; for a computed pattern build the text: \"a{\${n}}\".toRegex() [R3]/2" <<'E'
val n = 3
println(re { a{${n}} })
E
t re-x-matches "a true } ab}c/0" <<'E'
println(re { (?x) a # c }.find("a")?.value, "a".matches(re { (?x) a # c }))
println(re { \Q}\E }.find("a}b")?.value, re { [[:alpha:]}]+ }.find("ab}c")?.value)
E
t re-no-fence "s:1: re has no {{ }} fence (sh, awk and make have one), so the inner braces would be part of the text; for text that starts with '{' put a blank first: re { {…} } [D1]/2" <<'E'
println(re {{ \d{2} }})
E
t jq-no-fence "s:1: jq has no {{ }} fence (sh, awk and make have one), so the inner braces would be part of the text; for text that starts with '{' put a blank first: jq { {…} } [D1]/2" <<'E'
println(jq([a: 7]) {{ a }})
E
t awk-assign-operand "[z, b, c, min is 2]/0" <<'E'
run { sh -c 'printf "a 1\nb 2\nc 3\n" > data.txt; printf "z 9\n" > min=0' }
val f = "min=0"
println(awk([min: 2], f, "data.txt") { $2 >= min { print $1 } END { print "min is " min } }.lines())
E
t awk-incr-div "[0.5, }, /]/0" <<'E'
run { sh -c 'echo a > one.txt' }
println(awk("one.txt") { { print NR++ / 2 ; print "}" } END { print "/" } }.lines())
E
t sh-brace-word "{a,b} in grp/0" <<'E'
sh { echo {a,b} }
sh { f() { echo in; }; f; { echo grp; } }
E
t sh-tight-brace "s:1: unfinished sh block: as in sh, a '}' ends it only as a word of its own (after a blank, ';' or a line end): sh { echo a }, not sh { echo a}; braces inside a word ({a,b}) are text [H1]/2" <<'E'
sh{echo tight}
E
t sh-dash-operand "-rf x c/0" <<'E'
val x = "-rf"
sh(x) { printf '%s\n' "$1" }
run { sh -c 'echo $1' zero x }
sh("a", ["b", "c"], "d") { echo "$3" }
E
t sh-null-operand "s:1: \$2 of sh -c is null; for 'maybe nothing' write \${x?}/1" <<'E'
sh("a", null) { echo "$1" }
E
t d29-block-name "s:1: this lambda's value is used, but it ends in sh { }, which runs the command and gives null; write sh { … }.ok() for a test, .text() for the output, .status() for the exit status [D29]/2" <<'E'
println([1, 2].map { sh { echo x } })
E
# options of library methods and prelude functions (spec/16 L1): a box before the trailing lambda
t opt-join "[<1>, <2>] 1; 2 1-2! a+b/0" <<'E'
val xs = [1, 2]
println(xs.joinToString(prefix = "[", postfix = "]") { "<$it>" })
println(xs.joinToString(separator = "; "), xs.joinToString("-", postfix = "!"), ["a", "b"].joinToString(separator = "+", prefix = null))
E
t opt-unknown-known "s:1: joinToString has no option 'sep'; its options are separator, prefix, postfix [D8]/2" <<'E'
println([1].joinToString(sep = ","))
E
# a receiver the compiler cannot know: a name no kind's method of that name takes is D8
t opt-unknown-runtime "s:2: joinToString has no option 'sep'; its options are separator, prefix, postfix [D8]/2" <<'E'
fun f() = [1, 2]
println(f().joinToString(sep = ","))
E
t opt-none-runtime "s:2: joinToString takes no options (no name = value) on a string/1" <<'E'
fun f() = " x "
println(f().joinToString(separator = 1))
E
t opt-twice "s:2: joinToString: 'separator' is given twice, in order and by name/1" <<'E'
fun f() = [1, 2]
println(f().joinToString(",", separator = ";"))
E
t opt-positional "s:1: task takes 1 argument and its options by name: task(\"name\", deps = [\"a\"]) { … } [D8]/2" <<'E'
task("b", ["a"]) { }
E
t opt-lambda-named "s:2: named arguments need a function declared with fun, or one of the prelude [D8]/2" <<'E'
val g = { x -> x }
println(g(x = 1))
E
t opt-task "a b/0" b <<'E'
task("a") { println("a") }
task("b", deps = ["a"], desc = null) { println("b") }
E
t opt-safe "null x1/0" <<'E'
val n = null
println(n?.joinToString(prefix = "x"), [1]?.joinToString(prefix = "x"))
E

# soft block names (spec/16 L7): cli and sel are blocks unless the script declares the name
t soft-val-cli "docker 2/0" <<'E'
val cli = "docker"
val sel = 1
println(cli, sel + 1)
E
t soft-fun "3 2 2/0" <<'E'
println(cli(), sel(1), cli2([1, 2]))
fun cli() = 3
fun sel(x) = x + 1
fun cli2(x) = x.size
E
t soft-call-above "2/0" <<'E'
println(cli([1, 2]))
fun cli(x) = x.size
E
t soft-block-above "s:2: 'sel' is used as the query block on line 1; a function of this name stands above its first use (functions are known in the whole file), or give it another name [D3]/2" <<'E'
val q = sel { .a }
fun sel(f) = f(1)
E
t soft-lambda-param "[2, 3] sel { .a }/0" <<'E'
println([1, 2].map { sel -> sel + 1 })
println(sel { .a })
E
t soft-later-val "1/0" <<'E'
val q = { sel { .a } }
println(1)
val sel = 1
E
t soft-scope-restored "x sel { .a }/0" <<'E'
try { throw "x" } catch (sel) { println(sel) }
println(sel { .a })
E
t soft-declared-hint "s:2: expression expected near '.'; 'sel' is declared on line 1, so sel { } is not the query block there [D2]/2" <<'E'
val sel = 1
val q = sel { .a }
E
t soft-cli-block "2/0" -vv <<'E'
val o = cli(args) { -v, --verbose: count }
println(o.verbose)
E
t soft-hard-names "s:1: 'sql' is a block language and cannot be a name [D3]/2" <<'E'
val sql = 1
E

# prelude names of spec/16 (L5): async tasks are built (WP4); a declaration shadows the names
t prelude16-stub "function 1/0" <<'E'
println(scope)
println(scope { 1 })
E
t prelude16-shadow "4 ok/0" <<'E'
val math = 3
fun script() = "ok"
println(math + 1, script())
E


t rv-cli-nested "1/0" <<'E'
println(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(1)))))))))))))))))))))))))))))))))))))))))
fun cli(x) = x
E
t rv-nested-fun "sel { .a }/0" <<'E'
println(sel { .a })
fun g() { fun sel(f) = f(); return sel { 1 } }
E
t rv-sibling-scopes "1/0" <<'E'
if (false) { val q = sel { .a } }
if (true) { fun sel(f) = f(1); println(sel { it }) }
E
t rv-unbraced-body "sel { .x }/0" <<'E'
if (false) val sel = 1
println(sel { .x })
E
t rv-destructured-after "1/0" <<'E'
val (sel, x) = [1, { sel { .x } }]
println(sel)
E
t rv-lambda-param-template "7/0" <<'E'
val f = { sel -> "${sel { 7 }}" }
println(f({ g -> g() }))
E
t rv-hint-first-token "s:2: expression expected near '*' [D2]/2" <<'E'
val sel = 1
val q = sel { 1 +* 2 }
E
t rv-prelude16-later-val "usage: tool FILE/0" <<'E'
fun usage() { println("usage: $script FILE") }
val script = "tool"
usage()
E
t rv-prelude-no-options "s:1: println takes no options (no name = value) [D8]/2" <<'E'
println(1, sep = "x")
E
t rv-safe-named-lazy "null/0" <<'E'
fun g(a) = a
val x = g(null)
fun f() { println("called"); return "," }
println(x?.joinToString(separator = f()))
E
t rv-method-no-options "s:2: filter takes no options (no name = value); named arguments work for functions declared with fun (and copy) and for a method's options [D8]/2" <<'E'
fun g(x) = x
g([1]).filter(transform = 1)
E
t rv-method-map-columns "s:2: map has no option 'transform'; its options are columns [D8]/2" <<'E'
fun g(x) = x
g([1]).map(transform = 1)
E
t rv-join-fn-before-box "2-4/0" <<'E'
println([1, 2].joinToString({ it * 2 }, separator = "-"))
E
t rv-parse-only "error csv/0" <<'E'
try { "a,b\n1".parseCsv(5) } catch (e: ParseFailure) { println("parse") } catch (e) { println(e.kind) }
try { "a\"b".parseCsvRows() } catch (e: ParseFailure) { println(e.format) }
E

# Syntax, numeric and collection diagnostics for common mistakes.
t ux-run-slash-comment "a http://x a//b/0" <<'E'
run {
  // a comment line, as # is
  echo a
  echo http://x a//b
}
E
t ux-run-slash-after "s:1: a comment needs its own line in a command block; here // and the words after it would be arguments of the command; for the text quote it: '//' [E7]/2" <<'E'
run { echo a   // not a comment here
}
E
t ux-run-slash-star "s:1: a comment needs its own line in a command block; here /* and the words after it would be arguments of the command; for the text quote it: '/*' [E7]/2" <<'E'
run { ls /* x */ }
E
t ux-text-pq "half 3.5 0.3 3.33 10/3 s:3: 10/3 is a fraction with no decimal form, so it is not put into text quietly ('/' is exact): for integer division write a div b, for a decimal x.decimal(2) or \"%.2f\".format(x), for the fraction itself x.toString()/1" <<'E'
println("half ${7 / 2}", 0.1 + 0.2, (10 / 3).decimal(2), (10 / 3).toString())
val avg = 10 / 3
println("avg ${avg}")
E
t ux-println-pq "s:1: 1/3 is a fraction with no decimal form, so it is not put into text quietly ('/' is exact): for integer division write a div b, for a decimal x.decimal(2) or \"%.2f\".format(x), for the fraction itself x.toString()/1" <<'E'
println(1 / 3)
E
t ux-div "3 -3 -3 -4 division by zero div takes integers, not 1.5; for the exact quotient write a / b, rounded down a.floorDiv(b), or round first: x.roundToInt()/0" <<'E'
println(7 div 2, -7 div 2, 7 div -2, (-7).floorDiv(2))
try { println(1 div 0) } catch (e) { println(e.message) }
try { println(1.5 div 2) } catch (e) { println(e.message) }
E
t ux-take-quot "s:2: a quotient as the count or index of take: '/' is exact, so this works only when the division comes out whole (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt() [D34]/2" <<'E'
val xs = [1, 2, 3]
println(xs.take(xs.size / 2))
E
t ux-range-quot "s:1: a quotient as a range end: '/' is exact, so this works only when the division comes out whole (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt() [D34]/2" <<'E'
for (i in 0 until 7 / 2) println(i)
E
t ux-intdiv-hint "s:1: a number has no method 'intdiv'; dialectsh script says a div b (integer division toward zero, as Groovy's intdiv); a.floorDiv(b) rounds down/1" <<'E'
println(7.intdiv(2))
E
t ux-json-exact "true 2.5 1000 true match true/0" <<'E'
val c = "{\"ratio\": 0.1, \"n\": 2.50, \"big\": 1e3}".parseJson()
val w = when (c.ratio) {
  0.1 -> "match"
  else -> "no"
}
println(c.ratio == 0.1, c.n, c.big, c.big is Int, w)
val d = json { {"r": 0.1} }
println(d.r == 0.1)
E
t ux-sql-exact "true 0.30000000000000004 0.5/0" <<'E'
val db = sqlite.open(":memory:")
val r = sql(db) { select 0.1 as x, 0.1 + 0.2 as y }[0]
println(r.x == 0.1, r.y, sql(db) { select ${0.25} * 2 as z }[0].z)
E
t ux-fun-run "s:1: fun build() = run { … } would give the command's output as text, so a call as a statement would show nothing: to run the command write fun build() { run { … } }; for its output write = run { … }.text() [D32]/2" <<'E'
fun build() = run { echo building }
build()
E
t ux-fun-run-text "hi/0" <<'E'
fun now() = run { echo hi }.text()
println(now())
E
t ux-sh-set-e "a s:1: sh: exit status 1/1" <<'E'
sh {
  echo a
  false
  echo b
}
E
t ux-sh-set-e-off "after 1/0" <<'E'
println(sh { set +e; false; echo after }.text(), sh { false | cat }.status())
E
t ux-dash-marker "xa/0" <<'E'
val o = ["-n", "x"]
run { echo ${o!} }
val none = []
run { echo a ${none!} }
E
t ux-dash-marker-alone "s:2: \${x!} passes a value or a list as whole words that may be options; it stands alone, not in quotes or with other text [E17]/2" <<'E'
val x = "-n"
run { echo "${x!}" }
E
t ux-dash-after-option "-m| -5 degrees| s:4: argument 3 of printf starts with '-' and looks like an option, after -m: if it is -m's value write \${x!} (it may start with '-'), or join them: -m=\$x or -m\$x/1" <<'E'
val msg = "-5 degrees"
run { printf '%s|\n' -m $msg }
val v = "-v"
run { printf "%s|" -m $v }
E
t ux-dash-printf-hint "-v s:3: argument 2 of printf starts with '-' (a value is never an option): a '--' after printf's format is printed; put it first: printf -- '%s\\n' \$x, or write \${x!}/1" <<'E'
val v = "-v"
run { printf -- '%s\n' $v }
run { printf '%s' $v }
E
# trouble to the left of a "no" is not hidden by it: grep's 2 in the first stage raises though the last stage says 1
t ok-trouble-left "false false 1 s:4: grep: exit status 2 note: for grep a status above 1 is trouble, not 'no', so .ok() raises; for any failure as false write .status() == 0, or take the status as an answer: .allow([grep: 2])/2" <<'E'
println(run { grep a | grep x }.input("a").ok())
println(run { grep "[" 2>/dev/null | grep x }.allow([grep: 2]).input("a").ok())
println(run { grep "[" 2>/dev/null | grep x }.input("a").status())
println(run { grep "[" 2>/dev/null | grep x }.input("a").ok())
E
t ux-ok-status "false false grep: /nonexistent-ux: No such file or directory s:2: grep: exit status 2 note: for grep a status above 1 is trouble, not 'no', so .ok() raises; for any failure as false write .status() == 0, or take the status as an answer: .allow([grep: 2])/2" <<'E'
println(run { sh -c "exit 6" }.ok(), run { grep -q zzz /dev/null }.ok())
println(run { grep -q root /nonexistent-ux }.ok())
E
t ok-grep-invalid "2 false caught 2/0" <<'E'
val status = run { grep "[" 2>err }.input("abc").status()
println(status, status == 0)
try { println(run { grep "[" 2>err }.input("abc").ok()) } catch (e: CommandFailure) { println("caught", e.status) }
E
t ux-data-size "'size' on a map read from data could be its field or its count: write m[\"size\"] for the field (null when missing), m.count() for the count 'keys' on a map read from data could be its field or its keys: write m[\"keys\"] for the field (null when missing), m.map { k, _ -> k } for the keys 2 3 [size, a] 1/0" <<'E'
val m = "{\"size\": 3, \"a\": 1}".parseJson()
try { println(m.size) } catch (e) { println(e.message) }
try { println(m.keys) } catch (e) { println(e.message) }
println(m.count(), m["size"], m.map { k, _ -> k }, [a: 1].size)
E
t ux-sql-quote-var "s:3: \$pat inside SQL quotes is text, not the script's pat; values are bound outside the quotes: '%' || \$pat || '%' (|| joins text in SQL) [S6]/2" <<'E'
val db = sqlite.open(":memory:")
val pat = "x"
println(sql(db) { select '%$pat%' as p })
E
t ux-sql-quote-ok "[[p: %x%, q: \$other]]/0" <<'E'
val db = sqlite.open(":memory:")
val pat = "x"
println(sql(db) { select '%' || $pat || '%' as p, '$other' as q })
E
t ux-awk-var "s:2: min in awk { } is awk's own variable (empty unless the program sets it), not the script's min; give it to awk: awk(min = min) { … } [A2]/2" <<'E'
val min = 2
println(awk { $1 > min }.input("1\n3\n").text())
E
t ux-awk-var-given "3 2/0" <<'E'
val min = 2
println(awk([min: min]) { $1 > min }.input("1\n3\n").text(), awk { BEGIN { n = 2; print n } }.text())
E
# the names of a map literal in any place; another argument that may be a map stops the check
t ux-awk-var-file-first "s:3: max in awk { } is awk's own variable (empty unless the program sets it), not the script's max; give it to awk: awk(max = max) { … } [A2]/2" <<'E'
val min = 2
val max = 3
println(awk("f.txt", [min: min]) { $1 > min && $1 < max })
E
t ux-awk-var-file-given "3 3/0" <<'E'
run { printf '1\n3\n' > f.txt }
val min = 2
val f = "f.txt"
val vars = [min: min]
println(awk("f.txt", [min: min]) { $1 > min }.text(), awk(f, vars) { $1 > min }.text())
E
t ux-jq-var "s:2: \$key in jq { } is jq's own variable (not defined here), not the script's key; a script value goes in as \${key} [Q2]/2" <<'E'
val key = "a"
println(jq([a: 1]) { .[$key] })
E
t ux-jq-var-ok "[1] [1]/0" <<'E'
val key = "a"
println(jq([a: 1]) { .[${key}] }, jq([a: 1]) { .a as $key | $key })
E
# reduce/foreach bind only their pattern, not the (init; update) after it
t ux-jq-var-reduce "s:2: \$y in jq { } is jq's own variable (not defined here), not the script's y; a script value goes in as \${y} [Q2]/2" <<'E'
val y = 5
println(jq([1, 2]) { reduce .[] as $x (0; . + $y) })
E
t ux-jq-var-patterns "[3] [[1, 3]] [3] [1]/0" <<'E'
val x = 0; val a = 0; val b = 0; val p = 0
println(jq([1, 2]) { reduce .[] as $x (0; . + $x) }, jq([1, 2]) { [foreach .[] as $x (0; . + $x)] | [.[0], .[1]] }, jq([1, 2]) { . as [$a, $b] | $a + $b }, jq([p: 1]) { . as {p: $p} ?// [$p] | $p })
E
t ux-type-literal "s:1: val n is declared Int, but its value is a String [D33]/2" <<'E'
val n: Int = "abc"
E
t ux-type-run "4 s:1: parameter x of twice is declared Int, but its value is a string/1" <<'E'
fun twice(x: Int): Int = x * 2
println(twice(2))
println(twice("2"))
E
t ux-type-list "s:1: val l is declared List<Int>, but element 1 of its value is a string/1" <<'E'
val l: List<Int> = "[1, \"a\"]".parseJson()
E
t ux-type-unknown "s:1: unknown type 'Foo'; a type is one of String, Int, Rational, Double, Number, Boolean, List, Map, Range, Function, Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response, Bytes, Sequence, File, Table, TableStream, Row, Any, Unit, a data class, or (A) -> B [D5]/2" <<'E'
val x: Foo = 1
E
t ux-type-hint "s:1: unknown type 'Char'; a character is a one-character String; a type is one of String, Int, Rational, Double, Number, Boolean, List, Map, Range, Function, Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response, Bytes, Sequence, File, Table, TableStream, Row, Any, Unit, a data class, or (A) -> B [D5]/2" <<'E'
val c: Char = "a"
E
t ux-type-double "s:1: val d is declared Double, but its value is a Rational; a decimal is exact in dialectsh script (a Rational): declare it Number or Rational, or write x.toDouble() [D33]/2" <<'E'
val d: Double = 0.5
E
t ux-type-ok "1 null [x: 1] 2 3 2.5/0" <<'E'
val a: Int = 1
val b: String? = null
val c: Map<String, Int> = [x: 1]
val f: (Int) -> Int = { it + 1 }
data class P(val name: String, val age: Int)
val p = P("a", 3)
var t: Number = 1
t = 2.5
println(a, b, c, f(1), p.age, t)
E
t ux-type-assign "s:2: var n is declared Int, but its value is a String [D33]/2" <<'E'
var n: Int = 1
n = "x"
E
t ux-fun-main "s:1: fun main() is never called: a script runs from its first line and has no entry point; call main() at the end, or write the code at the top level [D35]/2" <<'E'
fun main() {
  println("never")
}
E
t ux-fun-main-called "ran/0" <<'E'
fun main() {
  println("ran")
}
main()
E
t ux-bare-lambda "s:1: a lambda that nobody calls: { … } on its own line is a lambda in dialectsh script (as in Kotlin), not a block, so its code would never run; for a scope write if (true) { … }, or a function [D35]/2" <<'E'
{ println("never") }
E

printf 'sh {\r\n  echo done\r\n}\r\nprintln(awk { BEGIN { print "x" }\r\n }.text().length)\r\n' | t crlf-blocks "done 1/0"
printf '\357\273\277println(1)\n' | t bom-start "1/0"

# null in a template is an error naming the hole; println(null) and toString() still show it
t r2-tmpl-null 'null null xnull - s:3: ${cfg.outDir} is null: the map has no key '"'"'outDir'"'"' (it has outdir); if nothing is meant write ${cfg.outDir ?: ""}, to show the word ${cfg.outDir.toString()}/1' <<'E'
val cfg = """{"outdir": "build"}""".parseJson()
println(null, null.toString(), "x" + null.toString(), "${cfg.outDir ?: "-"}")
val dir = "${cfg.outDir}/cache"
E
t r2-tmpl-null-name 's:2: ${x} is null, and a template does not turn null into the text null; if nothing is meant write ${x ?: ""}, to show the word ${x.toString()}/1' <<'E'
val x = null
println("a $x b")
E
t r2-tmpl-null-lit 's:1: null in a template: a template does not turn null into the text null; to show the word write it as text [D2]/2' <<'E'
println("a ${null}")
E
# . and .. never come from a wildcard, in glob() and in a command word
mkdir -p gd && touch gd/.cache gd/k
t r2-glob-dots "[gd/.cache] gd/.cache [gd/.cache] [gd/../gd/.cache]/0" <<'E'
println(glob("gd/.*"))
run { echo gd/.* }
println(File("gd").glob(".*"), glob("gd/../gd/.c*"))
E

# the main body's finally runs on exit() and on a signal, before onExit; the status is the exit's or 128+n
t r2-finally-exit "usage fin onExit 2/2" <<'E'
onExit { e -> println("onExit", e.status) }
try {
  if (args.size == 0) { println("usage"); exit(2) }
} catch (e) { println("caught") } finally { println("fin") }
E
t r2-finally-signal "start inner outer cmd onExit 143 SIGTERM/143" <<'E'
onExit { e -> println("onExit", e.status, e.signal) }
try {
  try { println("start"); run { /bin/sh -c 'kill -TERM $PPID; sleep 5' } } finally { println("inner") }
  println("not reached")
} catch (e) { println("caught") } finally { println("outer"); println(run { echo cmd }) }
E
# a finally that fails on the way out is told, and the exit goes on
t r2-finally-fails "finally: s:1: division by zero/4" <<'E'
try { exit(4) } finally { println(1 / 0) }
E
t r2-finally-fails2 "finally: s:1: division by zero after/4" <<'E'
try { try { exit(4) } finally { println(1 / 0) } } finally { println("after") }
E
# onExit runs before the script's jobs are dealt with: onExit { srv.kill() } ends a server; exit(n) and an error kill
# the jobs still running; the body's end waits for them
t r2-onexit-kills-job "body done onExit ran fast/0" <<'E'
val t0 = now()
val j = run { sleep 4 }.start()
onExit { j.kill(); println("onExit ran"); println(if (now() - t0 < 2) "fast" else "slow") }
println("body done")
E
t r2-exit-kills-job "fast s:3: the job 'sleep' was still running and is ended, as the script ends/1" <<'E'
val t0 = now()
onExit { println(if (now() - t0 < 2) "fast" else "slow") }
val j = run { sleep 4 }.start()
exit(1)
E
t r2-throw-kills-job "s:4: oops fast s:3: the job 'sleep' was still running and is ended, as the script ends/1" <<'E'
val t0 = now()
onExit { println(if (now() - t0 < 2) "fast" else "slow") }
val j = run { sleep 4 }.start()
throw "oops"
E
t r2-end-waits-job "body onExit 0 s:1: sh: exit status 3 note: a job's standard input is closed: if it reads one, give it .input(text)/3" <<'E'
val j = run { sh -c "sleep 0.3; exit 3" }.start()
onExit { e -> println("onExit", e.status) }
println("body")
E

# a pure value dropped as a statement is D36 when compiled; a try body,
# a call of the script's own and an effectful method stay; the line's own error (D22) comes first
t r2-dropped-trim "s:2: the value of .trim() is dropped: it gives a new value and changes nothing; keep it (x = x.trim(…)) or use it [D36]/2" <<'E'
var s = " a "
s.trim()
E
t r2-dropped-eq "s:2: the answer of '==' is dropped; to assign write =; for a check write assert(…) or if (…) [D36]/2" <<'E'
var n = 1
n == 2
E
t r2-dropped-map "s:1: the value of .map() is dropped: it gives a new value and changes nothing; for its effects write forEach { } [D36]/2" <<'E'
[1, 2].map { println(it) }
E
t r2-dropped-arith "s:2: arithmetic on its own line is dropped: its value is never used [D36]/2" <<'E'
val n = 1
n + 1
E
t r2-dropped-kept "1 bad 2/0" <<'E'
val xs = []
fun f(x) { println(x) }
f(1)
try { "x".toInt() } catch (e) { println("bad") }
xs.add(2)
println(xs[0])
E
t r2-dropped-d22 "s:1: a list has no method 'trim' [D22]/2" <<'E'
[].trim()
E

# SIGPIPE ignored when this script started (a container started so, `trap '' PIPE` above): commands inherit that, as
# from bash, so a write to a closed pipe is an error, not a death by SIGPIPE; the checks that want the death skip
pipeign=false; v=$(sed -n 's/^SigIgn:[[:space:]]*//p' /proc/$$/status 2>/dev/null); v=${v#????????????}; [ -n "$v" ] && [ $(( 0x$v & 0x1000 )) -ne 0 ] && pipeign=true
if [ $pipeign = true ]; then echo "skip r2-sigpipe-own (SIGPIPE ignored on entry)"; echo "skip r2-sigpipe-file (SIGPIPE ignored on entry)"; else
# a command that meets the script's own closed stdout ends the script
# by SIGPIPE (status 141 to the shell), quietly, after finally; when stdout is not a pipe, it is reported
cat > p.dsh <<'E'
try { run { seq 1 100000 } } finally { eprintln("fin") }
println("after")
E
# the status comes from sh, not from timeout: some timeout programs (uutils, which ignores SIGPIPE) report a
# child killed by SIGPIPE as 13 instead of re-raising it
timeout 15 sh -c '"$0" p.dsh 2>pe.txt; echo $? > ps.txt' "$D" | head -c 2 > /dev/null
pw="$(cat ps.txt) $(tr '\n' ' ' < pe.txt)"
if [ "$pw" = "141 fin " ]; then echo "ok r2-sigpipe-own"; else echo "BAD r2-sigpipe-own: got '$pw'"; bad=1; fi
echo 'run { sh -c "kill -PIPE \$\$" }' > p.dsh
pw=$(timeout 15 "$D" p.dsh 2>&1 > /dev/null; echo "/$?")
pw=$(printf %s "$pw" | sed "s,[^ ]*p\.dsh:,p:,g" | tr '\n' ' ')
if [ "$pw" = "p:1: sh: killed by signal 13 /141" ]; then echo "ok r2-sigpipe-file"; else echo "BAD r2-sigpipe-file: got '$pw'"; bad=1; fi
fi

# .timeout over a block of several commands is the whole block's budget;
# .input stays E23 and says what to write
t r2-block-timeout "a s:5: sleep: timed out after 1 s, the block's budget/124" <<'E'
run {
  echo a
  sleep 0.7
  sleep 0.7
}.timeout(1)
E
t r2-block-input "s:4: a block of several commands has no one standard input: give .input(…) to the command that reads it, in a block of its own (run { cmd }.input(text)), or pipe it in the block (printf … | cmd) [E23]/2" <<'E'
run {
  cat
  cat
}.input("x")
E

# sleep and a command word refuse NaN and Infinity; format and toJson say NaN, not -nan
t r2-nonfinite "sleep needs seconds (a finite number 0 or more), not NaN sleep needs seconds (a finite number 0 or more), not Infinity Infinity is not a command argument: a Double that is NaN or infinite has no value to give; check it first NaN|  NaN|Infinity|-Infinity| toJson: JSON has no NaN/0" <<'E'
val n = 0.toDouble() / 0
try { sleep(n) } catch (e) { println(e.message) }
try { sleep(1.toDouble() / 0) } catch (e) { println(e.message) }
try { run { echo ${1.toDouble() / 0} } } catch (e) { println(e.message) }
println("%.2f|%5.1f|%g|%-6f|".format(n, -n, 1.toDouble() / 0, -1.toDouble() / 0))
try { println([n].toJson()) } catch (e) { println(e.message) }
E

# a bare command block as a condition is D29 naming .ok(); capitalize gets a spelling
t r2-if-run "s:1: a condition needs a Boolean, and run { … } gives the command's output as text: to test whether the command succeeds write run { … }.ok() [D29]/2" <<'E'
if (run { test -d / }) println("dir")
E
t r2-if-run-ok "dir/0" <<'E'
if (run { test -d / }.ok()) println("dir")
E
t r2-capitalize "s:1: a string has no method 'capitalize'; dialectsh script says s.take(1).uppercase() + s.drop(1) [D22]/2" <<'E'
println("ab".capitalize())
E


# distinct, distinctBy, minus, removeAll and retainAll hash by dsh's equality (numbers by value,
# lists and maps by structure), not a scan per element; the mixed-kinds refusal stays
t r1-distinct-eq "[1, 0.5, a, null, true, [1, 2], [a: 1, b: 2], 1..3, NaN, NaN, -0.0, 1/1000000000000000001, 1e-18] [3, 1, 2] [x] [1, 4] [2, 3, 2.0] s:6: 'in' compares the text \"1/2\" with the number 0.5, which differ in dialectsh script (text is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"1/2\"/1" <<'E'
val nan = 0.0.toDouble() / 0.0.toDouble()
val wide = 1 / 1000000000000000001
println([1, 1.toDouble(), 0.5.toDouble(), 1/2, "a", "a", null, null, true, true, [1, 2], [1.toDouble(), 2], ["a": 1, "b": 2], ["b": 2, "a": 1.toDouble()], 1..3, 1..3, nan, nan, -0.0.toDouble(), 0, wide, wide, wide.toDouble()].distinct())
println([3, 1, 2, 3, 1].asSequence().distinct().toList(), ["x", "y", "x"].distinctBy { it.length })
val l = [1, 2, 3, 4, 2.toDouble()]; l.removeAll([2, 3]); val l2 = [1, 2, 3, 4, 2.toDouble()]; l2.retainAll([2, 3]); println(l, l2)
println([0.5.toDouble()].minus(["1/2"]))
E
t r1-distinct-fast "20000 10000 20000 true/0" <<'E'
val t0 = now()
val xs = (1..20000).toList()
println(xs.distinct().size, xs.minus((1..10000).toList()).size, xs.map { [it, "k${it}"] }.distinctBy { it[1] }.size, (now() - t0).toDouble() < 2.0)
E


# a selector's null is no key, for a list and a Sequence alike; false is compared, not taken for "none"
t r6-maxby-null "1 s:2: maxBy { }: the selector gave null, and a key is a number, a string or a list of them; give a key for every element (it.x ?: 0), or filter first/1" <<'E'
println([1, 2, 3].asSequence().maxBy { -it })
println([1, 2, 3].asSequence().maxBy { if (it == 1) null else it })
E
t r6-minby-null "s:1: minBy { }: the selector gave null, and a key is a number, a string or a list of them; give a key for every element (it.x ?: 0), or filter first/1" <<'E'
println([1, 2, 3].minBy { if (it == 2) null else it })
E
t r6-maxby-false "s:1: '<' compares two numbers or two strings, not a Boolean and a Boolean/1" <<'E'
println([1, 2, 3].asSequence().maxBy { it != 1 })
E


# -2^62 is an Int, so its ceiling and its roundToInt() are itself
t r7-r13-minint "-4611686018427387904 -2 -4611686018427387903 -4611686018427387904 -4611686018427387903 -4611686018427387904/0" <<'E'
val lo = -4611686018427387904
println(math.ceil(lo), math.ceil(-5/2), math.ceil(-4611686018427387903 - 1/2), lo.roundToInt(), (-4611686018427387903 - 1/2).roundToInt(), (-4611686018427387903 - 1/2).roundToInt("floor"))
E

# a regex branch of when (s) matches the whole subject; it used to never match
t when-regex "err:boom whole none null s:7: a when branch is a regex, which matches text, but the subject is an integer; write when (x.toString())/1" <<'E'
fun kind(s) = when (s) { re { ^ERR: (.*) } -> "err:" + re { ^ERR: (.*) }.find(s)!!.groups[1]; "x" -> "x"; else -> "none" }
println(kind("ERR: boom").replace(" ", ""))
val r = re { a+b }
println(when ("aab") { r -> "whole"; else -> "part" }, when ("xaab") { r -> "whole"; else -> "none" })
val n: String? = null
println(when (n) { r -> "m"; else -> "null" })
println(when (5) { re { 5 } -> "five"; else -> "no" })
E
# replaceFirst (Kotlin's), text and regex, as replace
t replace-first "baa xyz a#b2c3 1ab2c3 f0o hEllo héllo xa/0" <<'E'
println("aaa".replaceFirst("a", "b"), "xyz".replaceFirst("a", "b"))
println("a1b2c3".replaceFirst(re { \d }, "#"))
println("a1b2c3".replaceFirst(re { (\w)(\d) }) { it.groups[2] + it.groups[1] })
println(re { o }.replaceFirst("foo", "0"))
println("héllo héllo".replaceFirst(re { é }) { "E" })
println("a".replaceFirst("", "x"))
E

# call traces (spec/10 "Call traces"): the error line as before, then the script's functions, innermost first
tt trace-calls "s:2: null has no 'bar'; use ?.bar   at inner s:2)   at middle s:4)   at outer s:6)   at s:7/1" <<'E'
fun inner(m) {
  return m.bar
}
fun middle(x) = inner(x)
fun outer() {
  middle(null) }
outer()
E
# a lambda, a when as a value (a function of the compiler's own: its line is kept) and a try with finally that lets the error through
tt trace-lambda-finally "cleanup s:3: null has no 'foo'; use ?.foo   at pick s:3)   at lambda s:6)   at helper s:6)   at guarded s:8)   at s:9/1" <<'E'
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
tt trace-command "s:2: false: exit status 1   at deploy s:2)   at s:4/1" <<'E'
fun deploy(ok) {
  if (ok) run { true } else run { false } }
deploy(true)
deploy(false)
E
# recursion: the same line is counted; an error at the top level, or in a catch body, has no trace
tt trace-recursion "1 s:2: bottom   at f s:2)   (3 more of the line above)   at s:4/1" <<'E'
fun f(n) {
  if (n == 0) throw "bottom"; f(n - 1) }
println("x".length)
f(3)
E
tt trace-top-only "s:2: null has no 'x'; use ?.x/1" <<'E'
val m = null
println(m.x)
E
# an error out of db.use { } and db.transaction { }: the blocks keep the trace (they roll back and close first)
tt trace-db "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:4)   at work s:3)   at lambda s:8)   at s:8/1" <<'E'
fun bad(x) { return x.foo }
fun work(db) {
  db.transaction {
    bad(null)
  }
}
val db = sqlite.open(":memory:")
db.use { work(it) }
E
# DSH_NOTRACE leaves the trace out
t trace-off "s:1: boom/1" <<'E'
fun f() { throw "boom" }
f()
E
tt trace-catch-body "a s:3: boom/1" <<'E'
try { throw "a" } catch (v) {
  println(v)
  throw "boom" }
E
# the runtime blocks that run the script's code, clean up and raise its error again keep its trace (a task's body, which
# runs at the script's end, has no top-level line); and across await: the task's frames, then where it was awaited
tt trace-task "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at work s:2)   at lambda s:4)/1" build <<'E'
fun bad(x) { return x.foo }
fun work() { bad(null) }
task("lib") {
  work()
}
task("build", deps = ["lib"]) { println("not here") }
E
tt trace-writer "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:3)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
File("w.txt").useWriter { w ->
  bad(null)
}
E
tt trace-tempdir "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
File.withTempDir { d -> bad(null) }
E
tt trace-sequence "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
println([1, 2].asSequence().map { bad(null) }.toList())
E
tt trace-await "1 s:1: deep   at inner s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at mid s:4)   at lambda s:7)   in the task started at s:6, awaited at:   at s:10/1" <<'E'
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
tt trace-unawaited "end s:1: lost   at bad s:1)   at lambda s:3)   in the task started at s:2, never awaited/1" <<'E'
fun bad() { throw "lost" }
async {
  bad()
}
println("end")
E
tt trace-async-blocks "4 s:1: null has no 'foo'; use ?.foo (in the task started on line 3)   at bad s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at s:3/1" <<'E'
fun bad(x) { return x.foo }
println(withTimeout(5) { scope { 1 } } + [1].mapAsync { it }.size + awaitAll(async { 2 })[0])
scope { async { bad(null) } }
E
tt trace-timeout "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   in the task started at s:2, awaited at:   at s:2/1" <<'E'
fun bad(x) { return x.foo }
withTimeout(5) { bad(null) }
E
# a caught failure of a task leaves no trace behind for a later error
tt trace-caught-task "caught s:5: null has no 'y'; use ?.y/1" <<'E'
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
tt trace-task-finally "s:1: boom   at bad s:1)   at inTask s:2)   at lambda s:3)   in the task started at s:3, awaited at:   at caller s:3)   at s:4/1" <<'E'
fun bad() { throw "boom" }
fun inTask() { try { bad() } finally { } }
fun caller() { async { inTask() }.await() }
caller()
E
tt trace-task-finally-chain "s:1: null has no 'foo'; use ?.foo (in the task started on line 3)   at bad s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at mid s:4)   at lambda s:7)   in the task started at s:6, awaited at:   at top s:9)   at s:10/1" <<'E'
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
tt trace-test-body "s:1: fail   at bad s:1)   at lambda s:2)/1" test:foo <<'E'
fun bad() { throw "fail" }
test("foo") { bad() }
E
tt trace-task-throw "s:1: fail   at bad s:1)   at lambda s:2)/1" <<'E'
fun bad() { throw "fail" }
task("default") { bad() }
E
tt trace-timeout-caught "caught s:1: null has no 'foo'; use ?.foo   at bad s:1)   at later s:2)   at s:4/1" <<'E'
fun bad(x) { return x.foo }
fun later() { bad(null) }
try { withTimeout(5) { bad(null) } } catch (e) { println("caught") }
later()
E
tt trace-finally-own "s:1: null has no 'foo'; use ?.foo   at boom s:1)   at fromFin s:3)   at s:4/1" <<'E'
fun boom(x) { return x.foo }
fun fromTry() { boom(null) }
fun fromFin() { boom(null) }
try { fromTry() } finally { fromFin() }
E
tt trace-long-param "s:2: boom   at deepFunc s:2)   at caller s:4)   at s:6/1" <<'E'
fun deepFunc(this_is_a_very_long_parameter_name_exceeding_31_bytes) {
  throw "boom" }
fun caller() {
  deepFunc(1)
}
caller()
E
tt trace-one-line "s:1: boom   at f s:1)   at g s:1)   at s:1/1" <<'E'
fun f() { throw "boom" }; fun g() { f() }; g()
E
tt trace-try-on-fun-line "s:1: boom   at bad s:1)   at lambda s:2)   at f s:2)   at s:3/1" <<'E'
fun bad() { throw "boom" }
fun f() { [1].forEach { d -> try { bad() } finally { } } }
f()
E
# a lambda's key is its own as a named function's is: not a function's with the same
# parameter on its line, not another lambda's, not a try body's; a catch body's is never a function's
tt trace-lambda-fun-line "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   at s:1/1" <<'E'
fun a(x) { return x }; val g = { x -> x.foo }; g(null)
E
tt trace-fun-lambda-line "s:1: null has no 'foo'; use ?.foo   at a s:1)   at s:1/1" <<'E'
val g = { x -> x }; fun a(x) { return x.foo }; a(null)
E
tt trace-two-lambdas "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   (1 more of the line above)   at s:1/1" <<'E'
val f = { x -> x.foo }; val g = { x -> f(x) }; g(null)
E
tt trace-two-it-lambdas "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   (1 more of the line above)   at s:1/1" <<'E'
val f = { it.foo }; val g = { f(it) }; g(null)
E
tt trace-lambda-try-line "s:1: null has no 'foo'; use ?.foo/1" <<'E'
val f = { -> 1 }; try { val x = null; println(x.foo) } finally { }
E
tt trace-catch-fun-line "s:1: null has no 'foo'; use ?.foo/1" <<'E'
fun f(e) { return e }; try { throw "x" } catch (e) { val m = null; println(m.foo) }
E
# in a task, a finally's own error with the text of the try's is traced where the finally
# raised it; one that ends well leaves the try's trace
tt trace-task-finally-own "s:1: null where a value is needed (!!) (in the task started on line 4)   at bad s:1)   at fromFin s:3)   at lambda s:4)   in the task started at s:4, awaited at:   at s:5/1" <<'E'
fun bad() { val x: String? = null; return x!!.length }
fun fromTry() { bad() }
fun fromFin() { bad() }
val t = async { try { fromTry() } finally { fromFin() } }
t.await()
E
tt trace-task-finally-well "s:1: null where a value is needed (!!) (in the task started on line 4)   at bad s:1)   at fromTry s:2)   at lambda s:4)   in the task started at s:4, awaited at:   at s:5/1" <<'E'
fun bad() { val x: String? = null; return x!!.length }
fun fromTry() { bad() }
fun fromFin() { try { bad() } catch (e) { } }
val t = async { try { fromTry() } finally { fromFin() } }
t.await()
E
# a task's failure that ends the task that started it (never awaited there) says so, then
# the trace goes on with that task
tt trace-kid-unawaited "s:1: null has no 'foo'; use ?.foo (in the task started on line 2)   at bad s:1)   at lambda s:4)   in the task started at s:3, never awaited   in the task started at s:2, awaited at:   at s:8/1" <<'E'
fun bad(x) { return x.foo }
val t = async {
  async {
    bad(null)
  }
  1
}
t.await()
E

# dialectsh --check (spec/10 "Checking a script"): every error of the names in one run, file:line:col; nothing runs
ck check-names "s:1:9: unknown name 'undefinedOne' [D5] s:4:11: unknown name 'nope' [D5] s:5:14: unknown name 'alsoNope' [D5] s:7:5: 'a' is already declared in this block [D3] s:11:15: unknown name 'missing' [D5] s:13:11: unknown name 'h' [D5] s:14:1: unknown name 'x' [D5]/1" <<'E'
val a = undefinedOne + 1
println(a)
fun f(x) {
  val y = nope(x)
  return y + alsoNope
}
val a = 2
run { touch ran1 }
for (i in 0..2) {
  if (i == 1) break
  println(i + missing)
}
fun g() = h()
x = 3
E
t check-ran-nothing "no/0" <<'E'
println(if (File("ran1").exists()) "ran" else "no")
E
# a failed declaration still declares its name: the uses after it are not errors too
ck check-decl-recovers "s:1:9: unknown name 'nope' [D5]/1" <<'E'
val a = nope
println(a)
E
# with the names right, the errors of the code (D36, D24 …), each statement once
ck check-code "s:3:3: the value of .sorted() is dropped: it gives a new value and changes nothing; keep it (x = x.sorted(…)) or use it [D36] s:6:9: 'f' gives no value (its { } body has no return with a value); call it as a statement [D24]/1" <<'E'
val n = 1
fun f(xs) {
  xs.sorted()
}
onExit { run { touch ran2 } }
println(f([1]))
E
# clean: nothing printed, status 0, and nothing ran (not the top level, not onExit, not a default)
ck check-clean "/0" <<'E'
fun f(x = run { touch ran3 }.text()) = x
onExit { run { touch ran3 } }
run { touch ran3 }
println(f())
E
t check-clean-ran-nothing "no/0" <<'E'
println(if (File("ran2").exists() || File("ran3").exists()) "ran" else "no")
E
# a syntax error: the first one only (the parse does not go on after it)
ck check-syntax "s:2:13: expression expected near ')' [D2]/1" <<'E'
val a = nope
println(1 + )
val b = alsoNope
E
ck check-level3-onexit "s:1:1: onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal)/1" --untrusted=3 <<'E'
onExit { println("bye") }
E
ck check-level2-onexit "/0" --untrusted <<'E'
onExit { println("bye") }
E
got=$(timeout 15 "$D" --check nosuch.dsh 2>&1; echo "/$?"); case $got in *"nosuch.dsh: cannot open"*/2) echo "ok check-unreadable";; *) echo "BAD check-unreadable: $got"; bad=1;; esac
# the check loads the code (Lua's limits); level 3's onExit refusal comes with the
# other errors; dsh-dsh checks a file without .dsh as it runs one; -c is refused; a file that is not dsh is not read
"$D" --dialect lua -c 'print("fun big() {")
for i = 0, 209 do print("  val v"..i.." = "..i) end
print("  return v0 }")
print("println(big())")' | ck check-lua-limit "s:201:3: too many names in one function (more than 200); split it into smaller functions/1"
ck check-level3-onexit-more "s:1:1: onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal) s:2:9: unknown name 'nope' [D5]/1" --untrusted=3 <<'E'
onExit { println(1) }
val y = nope
E
printf 'val x = nope\n' > noext; ln -sf "$D" dsh-dsh
got=$(timeout 15 ./dsh-dsh --help 2>&1) && case $got in
  *"POSIX sh"*|*"--install-links"*|*"--dialect"*) false;;
  *"Runs dialectsh script only"*) echo "ok help-dsh-dsh";;
  *) false;;
esac || { echo "BAD help-dsh-dsh: $got"; bad=1; }
got=$(timeout 15 ./dsh-dsh --check noext 2>&1; echo "/$?"); [ "$got" = "noext:1:9: unknown name 'nope' [D5]
/1" ] && echo "ok check-dsh-dsh" || { echo "BAD check-dsh-dsh: $got"; bad=1; }
got=$(timeout 15 "$D" --check -c 'println(1)' 2>&1; echo "/$?"); case $got in *"--check takes files, not -c"*/2) echo "ok check-dashc";; *) echo "BAD check-dashc: $got"; bad=1;; esac
# at level 3 the check loads the code beside the onExit refusal; dsh-sh and dsh-dsh hold
# --check to the dialects they run (a .dsh file through dsh-sh, --dialect sh through dsh-dsh, as they run them)
"$D" --dialect lua -c 'print("onExit { println(1) }")
print("fun big() {")
for i = 0, 209 do print("  val v"..i.." = "..i) end
print("  return v0 }")' | ck check-level3-onexit-limit "s:1:1: onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal) s:202:3: too many names in one function (more than 200); split it into smaller functions/1" --untrusted=3
ln -sf "$D" dsh-sh; printf 'println(1)\n' > okc.dsh
for c in "./dsh-dsh --dialect bash --check noext|only dialectsh script/2" "./dsh-sh --dialect dsh --check okc.dsh|only sh/2" "./dsh-sh --check okc.dsh|/0" "./dsh-dsh --dialect sh --check okc.dsh|/0"; do
  got=$(timeout 15 ${c%%|*} 2>&1; echo "/$?"); got=$(printf %s "$got" | tr -d '\n'); case $got in *"${c#*|}") echo "ok check-one-dialect [${c%%|*}]";; *) echo "BAD check-one-dialect [${c%%|*}]: $got"; bad=1;; esac; done
mkfifo nodsh.fifo; got=$(timeout 5 "$D" --dialect sh --check nodsh.fifo 2>&1; echo "/$?"); rm -f nodsh.fifo; case $got in *"--check reads dialectsh script"*/2) echo "ok check-not-read";; *) echo "BAD check-not-read: $got"; bad=1;; esac
# --check also checks the text of sh { }, re { }, make { } and jq { } (the
# fixed parts of a block with values: a value's place holds an empty group in a re, its variable in jq), each error at
# its place in the .dsh file, at every level; nothing runs. Columns count characters ("é" is one)
cat > blk.dsh <<'E'
val s = "é" + nope
sh { touch ranblk; if true; then echo; }
val n = 3
val r = re { a${n}(b }
val rv = re { x+ }
val r3 = re {
  a ${rv}   # a comment (b
  (?<g>a)(?<g>b) }
val c = re { a\Cb }
val j = jq(n) { .a + ${n} | $nope }
sh {{ echo "}" ; done }}
make {
all:
	echo ok
endif
}
val nope2 = 1
val k = jq { $nope2 }
println("ü" + undefinedTwo)
E
BLKW="s:1:15: unknown name 'nope'; did you mean 'nope2'? [D5] s:2:1: sh: syntax error: end of file unexpected (expecting \"fi\") s:4:20: re: missing closing parenthesis s:8:15: re: two named subpatterns have the same name (PCRE2_DUPNAMES not set) s:9:15: re: \\C (one byte) is not allowed; positions count characters s:10:29: jq: \$nope is not defined s:11:1: sh: syntax error: \"done\" unexpected s:15:1: make: extraneous 'endif' s:18:14: \$nope2 in jq { } is jq's own variable (not defined here), not the script's nope2; a script value goes in as \${nope2} [Q2] s:19:15: unknown name 'undefinedTwo' [D5]/1"
ck check-blocks "$BLKW" < blk.dsh
ck check-blocks/2 "$BLKW" --untrusted < blk.dsh
ck check-blocks/3 "$BLKW" --untrusted=3 < blk.dsh
t check-blocks-ran-nothing "no/0" <<'E'
println(if (File("ranblk").exists()) "ran" else "no")
E
# good blocks, values in a re and a jq filter, a fence, an indented make block: nothing told
cat > blk.dsh <<'E'
val n = 2
val rv = re { x+ }
val r = re { ^a${rv}${n}$ }
val r2 = re {
  a  # c (
  b+
}
val j = jq(n) { [.[]? | . + ${n}] | length }
sh { echo "}" ; echo a }
sh {{ echo "{" }}
make {
  all:
	echo ok
}
println(r, j)
E
ck check-blocks-clean "/0" < blk.dsh
ck check-blocks-clean/2 "/0" --untrusted < blk.dsh
ck check-blocks-clean/3 "/0" --untrusted=3 < blk.dsh
# O3: the findings are on stdout, stderr stays empty
printf 'val a = nope\n' > so.dsh; got=$(timeout 15 "$D" --check so.dsh 2>err.txt; echo "/$?"); [ "$got" = "so.dsh:1:9: unknown name 'nope' [D5]
/1" ] && [ ! -s err.txt ] && echo "ok check-stdout" || { echo "BAD check-stdout: $got $(cat err.txt)"; bad=1; }

# "$m.key" with a map, a list or a File that has the member is an error naming
# ${m.key}; text and numbers keep Kotlin's meaning
t template-dot "a.txt 3.5 1 dir/x.tmp x a. \"\$m.key\" shows all of m (a map), then the text \".key\"; for the member write \${m.key}, for the text after the value \${m}.key \"\$xs.size\" shows all of xs (a list), then the text \".size\"; for the member write \${xs.size}, for the text after the value \${xs}.size \"\$p.name\" shows all of p (a P), then the text \".name\"; for the member write \${p.name}, for the text after the value \${p}.name \"\$f.name\" shows all of f (a File), then the text \".name\"; for the member write \${f.name}, for the text after the value \${f}.name/0" <<'E'
val name = "a"
val n = 3
val m = [key: 1]
val xs = [1, 2]
data class P(val name: String)
val p = P("z")
val f = File("dir/x")
println("$name.txt $n.5 ${m.key} $f.tmp ${f.name} $name.")
for (s in [{ "$m.key" }, { "$xs.size" }, { "$p.name" }, { "$f.name" }]) { try { println(s()) } catch (e) { println(e.message) } }
E
# "$x.w" is an error for every built-in object that has the member w (a range, Bytes,
# a regex, env, math, an XmlNode, script, an Error), a method named as a call; without the member the text stays
# (t/dsh/stdlib.sh has it at levels 2 and 3)
t template-dot-objects "a.txt 1..3.foo Bytes(size=2).foo a+.foo env.NO_SUCH_VAR_DOT math.foo XmlNode(#document).foo script.foo \${r.last} \${r.map()} \${b.size} \${b.toHex()} \${rx.pattern} \${rx.find()} \${env.PATH} \${env.toMap()} \${math.PI} \${math.sqrt()} \${x.name} \${x.elements()} \${script.name} \${e.message}/0" <<'E'
val r = 1..3
val b = "ab".toBytes()
val rx = re { a+ }
val x = "<a k=\"1\"/>".parseXml()
val name = "a"
println("$name.txt $r.foo $b.foo $rx.foo $env.NO_SUCH_VAR_DOT $math.foo $x.foo $script.foo")
for (s in [{ "$r.last" }, { "$r.map" }, { "$b.size" }, { "$b.toHex" }, { "$rx.pattern" }, { "$rx.find" }, { "$env.PATH" }, { "$env.toMap" }, { "$math.PI" }, { "$math.sqrt" }, { "$x.name" }, { "$x.elements" }, { "$script.name" }]) {
  try { println(s()) } catch (e) { println(e.message.substringAfter("member write ").substringBefore(",")) } }
try { 1 / 0 } catch (e) { try { println("$e.message") } catch (e2) { println(e2.message.substringAfter("member write ").substringBefore(",")) } }
E
# a File's method is named as a call; DSH_NOTRACE=0 keeps the trace, as unset does
t template-dot-method "\"\$f.size\" shows all of f (a File), then the text \".size\"; for the member write \${f.size()}, for the text after the value \${f}.size x.txt.bak/0" <<'E'
val f = File("x.txt")
try { println("$f.size") } catch (e) { println(e.message) }
println("$f.bak")
E
NT=0; t notrace-zero "s:1: boom   at bad s:1)   at f s:2)   at s:3/1" <<'E'
fun bad() { throw "boom" }
fun f() { bad() }
f()
E
NT=1
# the fast paths of 'in' on a list, '%', templates, '<' and string '+' answer
# and fail as the general paths do (mixed kinds, NaN, null, Doubles against Ints, fractions); traces through loops kept
t fast-in-list "[true, true, false, false, true, true, false, true, true, false, false, true, true] [E:'in' compares the text \"2\" with the number 2, E:'in' compares the text \"3\" with the number 3, false, true, E:'in' compares the text \"1/2\" with the number 0.5, E:contains() compares the text \"2\" with the number 2] [false, true, true, true, false, false]/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(",") } }
val nan = 0.0.toDouble() / 0.0.toDouble()
val xs = [1, "a", 2.0, null, true, [1], 1 / 2, nan, 4611686018427387903, "2x"]
println([1, 2, 3, 0, 4611686018427387903, "a", "b", null, true, false, nan, 0.5, [1]].map { v -> t { v in xs } })
println([t { "2" in [1, 2] }, t { 3 in ["1", "3"] }, t { 3 in ["1", "x"] }, t { 3 in ["3", 3] }, t { "1/2" in [0.5] }, t { [1, "2"].contains(2) }])
println([t { 9007199254740993 in [9007199254740992.0] }, t { 9007199254740992 in [9007199254740992.0] }, t { 7 in [7.0] }, t { 0 in [-0.0] }, t { "x" in [nan, null] }, t { 1 in [] }])
E
t fast-ops "[1, -1, 0, E:division by zero, E:'%' takes integers (it is Kotlin's rem), E:'%' takes integers (it is Kotlin's rem), 1, 0, E:'%' needs numbers] [a7b-3c4611686018427387903, x0.5y2.5ztrue, E:1/3 is a fraction with no decimal form, E:\${nul} is null, [a: 1]] [false, true, true, true, true, E:'<' compares two numbers or two strings, E:'<' compares two numbers or two strings] [1010, E:'+' joins the text \"10\" with 7, ab7, E:'+' joins text with null, 70.51/3, ff, E:toString takes no arguments]/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(";").substringBefore(",") } }
val a = 7
val b = -3
val z = 0
val h = 1 / 2
val nul = null
println([t { a % b }, t { -a % 3 }, t { b % b }, t { a % z }, t { 7.5 % 2 }, t { h % 1 }, t { a % 2.0 }, t { -4611686018427387904 % -1 }, t { nul % 2 }])
println([t { "a${a}b${b}c${4611686018427387903}" }, t { "x${h}y${2.5}z${true}" }, t { "x${1 / 3}" }, t { "x${nul}" }, t { "${[a: 1]}" }])
println([t { a < b }, t { b <= b }, t { a > 2.5 }, t { h < a }, t { "a" < "b" }, t { a < "b" }, t { nul < a }])
val s = "10"
println([t { s + s }, t { s + a }, t { "ab" + a }, t { s + nul }, t { a.toString() + h.toString() + (1 / 3).toString() }, t { 255.toString(16) }, t { a.toString(1, 2) }])
E
# '+' shows a number as a template does: a fraction with no decimal form is refused there too (tour "Numbers are exact")
# addAll(i, xs) checks i as add(i, x) does, a null too; drop(n) past the end at the largest Int is empty at once
t addall-null-drop-max "addAll: index null is out of range (0 to 2) [1, 2] [0, 1, 2, 4] [] [2, 3]/0" <<'E'
val xs = [1, 2]
val i = [a: 1]["b"]
try { xs.addAll(i, [3]) } catch (e) { println(e.message) }
println(xs)
xs.addAll([4])
xs.addAll(0, [0])
println(xs, [1, 2].drop(9223372036854775807), [1, 2, 3].drop(1))
E
# YAML: a single-quoted scalar with text after its closing quote is an error (it was cut there: 'O'Brien' gave O);
# a block scalar at the end of text without a line end gets none (clip and keep); |2 at the root counts from column 0
t yaml-quote-eof-root "parseYaml: line 1: text after the closing quote of a single-quoted scalar O'Brien \"hello\" \"hello world\" \"hello\\n\" \"a\" \"a\\n\\n\" [\"  first\\n  second\",\"x\"]/0" <<'E'
fun t(f) { try { return f() } catch (e) { return e.message.substringBefore(";") } }
println(t { "name: 'O'Brien'".parseYaml() }, "name: 'O''Brien' # c".parseYaml()["name"])
println("x: |\n  hello".parseYaml()["x"].toJson(), "x: >\n  hello\n  world".parseYaml()["x"].toJson(), "x: |\n  hello\n".parseYaml()["x"].toJson())
println("x: |+\n  a".parseYaml()["x"].toJson(), "x: |+\n  a\n\n".parseYaml()["x"].toJson())
println(["  first\n  second", "x"].toYamlAll().parseYamlAll().toJson())
E
# a json { } number that no dialectsh number keeps is the error parseJson gives, not null
t json-block-inexact "the number 123456789012.123456789 cannot be kept exactly [x: 1.5, y: 9007199254740993]/0" <<'E'
try { println(json { {"price": 123456789012.123456789} }) } catch (e) { println(e.message.substringBefore(" (")) }
println(json { {"x": 1.5, "y": 9007199254740993.0} })
E
# decimal(n, mode) on a Double whose shortest text has many digits (it was "too many digits to round exactly")
t decimal-mode-double "0 0 0.01 0.01 -0.01 0 2.68 2.67 0.12 0.13 123.456/0" <<'E'
val x = (1 / 3000).toDouble()
println(x.decimal(2), x.decimal(2, "half-even"), x.decimal(2, "up"), x.decimal(2, "ceiling"), (-x).decimal(2, "floor"), (-x).decimal(2, "down"))
val y = 2.675.toDouble()
println(y.decimal(2, "half-even"), y.decimal(2, "down"), 0.125.toDouble().decimal(2, "half-even"), 0.1250000000000001.toDouble().decimal(2, "half-even"), 123.456789012345.toDouble().decimal(3, "floor"))
E
t join-fraction "E:1/3 is a fraction with no decimal form E:2/3 is a fraction with no decimal form r: 0.25 2 1/3/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(",") } }
val x = 1 / 3
val s = "a"
var u = "q"
println(t { "result: " + x }, t { u += 2 / 3; u }, "r: " + 1 / 4 + " " + 2 + " " + x.toString())
E
tt fast-in-trace "1 s:1: 'in' compares the text \"3\" with the number 3, which differ in dialectsh script (text is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"3\"   at look s:1)   at walk s:3)   at s:5/1" <<'E'
fun look(xs, i) { return i in xs }
fun rem(a, b) { return a % b }
fun walk(xs) { var c = 0; for (i in 0 until 5) { if (look(xs, i)) c = c + rem(10, 4 - i) }; return c }
println(walk([1, 2]))
println(walk(["9", "3"]))
E
tt fast-mod-trace "s:2: division by zero   at rem s:2)   at walk s:3)   at s:4/1" <<'E'
fun look(xs, i) { return i in xs }
fun rem(a, b) { return a % b }
fun walk(xs) { var c = 0; for (i in 0 until 5) { if (look(xs, i)) c = c + rem(10, 4 - i) }; return c }
println(walk([4]))
E
tt fast-tcat-trace "s:1: \${x} is null, and a template does not turn null into the text null; if nothing is meant write \${x ?: \"\"}, to show the word \${x.toString()}   at show s:1)   at s:2/1" <<'E'
fun show(x) = "<$x>"
for (v in [1, "a", null]) show(v)
E

# trusted too: the text builders are capped as repeat is (64 MiB, spec/16 §1), the size kept as the text grows, so one value
# shown many times (a list of one long string, YAML aliases) is refused before its text is built.

t builders-cap 'joinToString-capped joinToString-capped toString-capped toString-capped toString-capped toString-capped toJson-capped toJson-capped toJson-capped toJson-capped toToml-capped toIni-capped text-capped/0' <<'E'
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
t builders-cap-yaml 'toJson-capped toJson-capped toString-capped 3000000 30/0' <<'E'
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
L0=$DSH_LIB L=${DSH_LIB:-$H/lib}
if [ -f "$L/rt/dshcore.lua" ]; then mkdir lowlib; cp -r "$L"/. lowlib/; sed -i 's/^local MAXSTR = 1 << 26 /local MAXSTR = 1 << 20 /' lowlib/rt/dshcore.lua; fi
echo 'try { "x".repeat(1048577); println("long") } catch (e) { println("low") }' > low.dsh
if [ "$(DSH_LIB=$T/lowlib DSH_NOCACHE=1 timeout 15 "$D" low.dsh 2>/dev/null)" = low ]; then export DSH_LIB=$T/lowlib DSH_NOCACHE=1
t builders-cap-low 'toYaml-capped toYaml-capped made toYamlAll-capped toXml-capped toXml-capped toJson-capped toString-capped joinToString-capped made made/0' <<'E'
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
# a misspelt name or member: the closest one is offered (compile time and run time)
t did-you-mean-name "s:2: unknown name 'cuont'; did you mean 'count'? [D5]/2" <<'E'
val count = 3
println(cuont)
E
t did-you-mean-method "s:1: a string has no method 'uppercse'; did you mean 'uppercase'? [D22]/2" <<'E'
println("abc".uppercse())
E
t did-you-mean-runtime "s:2: a list has no method 'fliter'; did you mean 'filter'?/1" <<'E'
val xs = [1, 2]
xs.fliter { it > 1 }
E
t substring-type "s:1: substring takes integer positions (start, end), not a string/1" <<'E'
println("abc".substring("a"))
E

t fty-result "s:2: val f is declared () -> Int, but it gave a string, not Int/1" <<'E'
val f: () -> Int = { "s" }
println(f())
E
t fty-property-set "s:4: property f of P is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
data class P(var f: (Int) -> Int)
val p = P({ it })
p.f = { "bad" }
println(p.f(2))
E
t fty-property-copy "s:2: property f of P is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
data class P(val f: (Int) -> Int)
println(P({ it }).copy(f = { "bad" }).f(2))
E
t fty-list "s:2: element 0 of val fs is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
val fs: List<(Int) -> Int> = [{ "bad" }]
println(fs[0](4))
E
t fty-map "s:2: the value of key a of val fs is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
val fs: Map<String, (Int) -> Int> = [a: { "bad" }]
println(fs["a"](4))
E
t fty-shared "true true null true/0" <<'E'
val raw = [[a: { it + 1 }]]
val fs: List<Map<String, (Int) -> Unit>> = raw
val first = fs[0]["a"]
fun read(xs: List<Map<String, (Int) -> Unit>>) = xs[0]["a"]
println(fs === raw, read(raw) === first, raw[0]["a"](2))
val bad = [{ "x" }, 1]
val original = bad[0]
try { val typed: List<() -> Int> = bad } catch (e) { println(original === bad[0]) }
E
t fty-alternating "true 3 checked/0" <<'E'
val rules = [{ it + 1 }, { "bad" }]
fun accept(xs: List<(Int) -> Number>) = xs.size
fun count(xs: List<(Int) -> Int>) = xs.size
accept(rules)
count(rules)
val first = rules[0]
for (i in 1..1000) { accept(rules); count(rules) }
println(first === rules[0], rules[0](2))
try { println(rules[1](2)) } catch (e) { println("checked") }
E
t fty-collections-in-call "null null/0" <<'E'
val apply: (List<(Int) -> Unit>) -> Unit = { println(it[0](1)) }
apply([{ it }])
val give: () -> Map<String, () -> Unit> = { [f: { 1 }] }
println(give()["f"]())
E
t fty-arg "2 s:3: val g is declared (Int) -> Int, and its argument 1 is a string, not Int/1" <<'E'
val g: (x: Int) -> Int = { it }
println(g(2))
println(g("s"))
E
t fty-unit-nullable "null null 3/0" <<'E'
val h: (Int, String) -> Unit = { a, b -> [a, b] }
println(h(1, "a"))
val n: (() -> Int)? = null
println(n)
fun ap(k: (List<Int>) -> Int, v: List<Int>): Int = k(v)
println(ap({ it.sum() }, [1, 2]))
E
t fty-receiver "s:1: a function type with a receiver (String.() -> R) is not in dialectsh script: take the receiver as the first parameter, (String) -> R, and call it as f(x) [D5]/2" <<'E'
fun f(g: String.() -> Unit) {}
E
t generic-ge "[1] [a: [1]]/0" <<'E'
val x: List<Int>=[1]; val y: Map<String,List<Int>>=[a:[1]]
println(x, y)
E
t let-extra "s:1: let takes one argument, not 2/1" <<'E'
println(1.let({ it }, 2))
E
t restep "[0] [10, 9, 8, 7, 6, 5, 4, 3, 2] [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]/0" <<'E'
println((0..1 step 2 step 1).toList(), (10 downTo 1 step 4 step 1).toList(), (0 until 10 step 3 step 1).toList())
E
t empty-sep '["","a",""] ["","abc"] -a-b- -ab/0' <<'E'
println("a".split("").toJson(), "abc".split("", 2).toJson(), "ab".replace("", "-"), "ab".replaceFirst("", "-"))
E
t pair-associate "s:1: dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b] (associate { [it, f(it)] }) [D12]/2" <<'E'
println([1].associate { it to it })
E
t receiver-scope "s:1: dialectsh script has no receiver scopes (.apply { … } with this as the value): write .also { it.add(1) }, naming the value it [D5]/2" <<'E'
[].apply { add(1) }
E
t date-checked "2024-02-29 bad bad bad bad bad bad 2000-01-01T00:00:00Z/0" <<'E'
for (t in ["2024-02-29", "2026-02-30", "2023-02-29", "2026-01-01T00:00:0012Z", "2026-01-01T00:00:00.1234567891Z", "2026-01-01T00:00:60Z", "2026-04-31T00:00:00Z", "2000-01-01t00:00:00z"]) {
  try { println(DateTime(t)) } catch (e: Error) { println("bad") } }
E
t toml-checked "parseToml: line 1: bad time '00:00:00..' parseToml: line 1: bad date-time '2026-02-30' parseToml: line 2: key a is an inline table ({ … }), which is complete where it is written 946684800/0" <<'E'
for (s in ["x=00:00:00..", "x=2026-02-30", "a={}\na.x=1"]) { try { println(s.parseToml()) } catch (e: Error) { println(e.message) } }
println("x=2000-01-01T00:00:00z".parseToml().x.toEpoch())
E
t toml-write-ctl 'x = "\b" true x = "a\r\nb" true x = "\u0001" true/0' <<'E'
for (v in ["\b", "a\r\nb", "\u0001"]) { val t = [x: v].toToml(); print(t); println(t.parseToml().x == v) }
E
t xml-root "r s:2: the document's root element is <r>, not <q>: doc.r is it/1" <<'E'
println("<r/>".parseXml().r.name)
println("<r/>".parseXml().q)
E
t groovy-hints2 "toRational() (exact), or toDouble() toIntOrNull() != null associate { [key, value] } (a two-element list for each element)/0" <<'E'
fun g(x) = x
for (b in [{ g("1").toBigDecimal() }, { g("1").isInteger() }, { g([1]).collectEntries { ["a", 2] } }]) { try { b() } catch (e) { println(e.message.substringAfter("says ")) } }
E
t table-eq-keys "1 1 1 2 2 1 1/0" <<'E'
println(Table.of([[k: [1]]]).join(Table.of([[k: [1.toDouble()]]]), "k").size)
println(Table.of([[k: [a: 1, b: 2]]]).join(Table.of([[k: [b: 2, a: 1]]]), "k").size)
println(Table.of([[k: 1], [k: 1.toDouble()]]).distinct().size)
println(Table.of([[a: "", b: "\u0000string:"], [a: "\u0000string:", b: ""]]).distinct().size)
println(Table.of([[a: 0.toDouble() / 0.toDouble()], [a: 0.toDouble() / 0.toDouble()]]).distinct().size)
println(Table.of([[a: DateTime("1970-01-01T00:00:00Z")], [a: DateTime("1970-01-01T01:00:00+01:00")]]).distinct().size)
println(Table.of([[a: [x: 1, y: 2]], [a: [y: 2, x: 1]]]).distinct().size)
E
t sql-any-kinds '[{"x":0.5,"ty":"real"},{"x":9007199254740993,"ty":"integer"}] [{"x":1,"ty":"integer"},{"x":"1","ty":"text"}]/0' <<'E'
println(sql(a = Table.of([[x: 0.5], [x: 9007199254740993]])) { select x, typeof(x) as ty from a }.toList().toJson())
println(sql(a = Table.of([[x: 1], [x: "1"]])) { select x, typeof(x) as ty from a }.toList().toJson())
E
# s.toAscii(): the table of iconv //TRANSLIT (core/translit.c), the same in every locale; repl for what has no ASCII
# form (CJK, emoji, a stray byte), "" drops it; a non-string repl is refused
tb to-ascii 'cafe naive AEroskobing strasse Lodz 1/2 EUR "q" Omega Privet (TM) (1) != m^2 uA|cafe ?? ?|cafe |x_y_|ok|1 1/2 x1/2 2 3/4kg toAscii needs a string, not an integer/0' <<'E'
val s = "café naïve Ærøskøbing straße Łódź ½ € “q” Ωmega Привет ™ ① ≠ ㎡ ㎂"
println(s.toAscii() + "|" + "cafe\u0301 日本 😀".toAscii() + "|" + "café 日本".toAscii("") + "|" + "x\u4e00y😀".toAscii("_") + "|" + (if ("plain".toAscii() == "plain") "ok" else "bad") + "|" + "1½ x½ 2¾kg".toAscii())
try { "é".toAscii(1) } catch (e) { println(e.message) }
E
# name resolution without a network: localhost from /etc/hosts through the C library (a static musl build has musl's
# own resolver), by http (curl's resolver thread) and bash's /dev/tcp. Port 1 is closed or answers: either way the
# name resolved; a name that does not resolve is "Could not resolve host" and "/dev/tcp/...: Invalid argument"
if grep -Eq '^[[:space:]]*(127\.0\.0\.1|::1)[[:space:]](.*[[:space:]])?localhost([[:space:]]|$)' /etc/hosts 2>/dev/null; then
t resolve-localhost-http "resolved/0" <<'E'
val m = try { http.get("http://localhost:1/", timeout = 10, expectSuccess = false); "answered" } catch (e) { e.message }
println(if (m.contains("resolve")) "not resolved: ${m}" else "resolved")
E
got=$(timeout 15 "$D" --dialect bash -c 'exec 3<>/dev/tcp/localhost/1' </dev/null 2>&1)
case $got in *"Invalid argument"*) echo "BAD resolve-localhost-tcp: $got" | tr '\n' ' '; echo; bad=1;; *) echo "ok resolve-localhost-tcp";; esac
else echo "skip resolve-localhost (no localhost line in /etc/hosts)"; fi
rm -rf "$T"
exit $bad
